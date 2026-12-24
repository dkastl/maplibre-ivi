// maplibre-ivi: MapLibre Native rendered into a Flutter texture on
// ivi-homescreen, for Dart FFI. See docs/texture-plugin.md.
//
// Copyright (c) 2026, the maplibre-ivi contributors. BSD-2-Clause.

#include "maplibre_ivi.h"

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl3.h>

#include <flutter_texture_registrar.h>
#include <ihs/platform_view.h>

#include <mln/gfx/backend_scope.hpp>
#include <mln/gfx/context.hpp>
#include <mln/gl/renderable_resource.hpp>
#include <mln/gl/renderer_backend.hpp>
#include <mln/map/bound_options.hpp>
#include <mln/map/camera.hpp>
#include <mln/map/map.hpp>
#include <mln/map/mode.hpp>
#include <mln/map/map_observer.hpp>
#include <mln/map/map_options.hpp>
#include <mln/renderer/renderer.hpp>
#include <mln/renderer/renderer_frontend.hpp>
#include <mln/storage/resource_options.hpp>
#include <mln/style/conversion/geojson.hpp>
#include <mln/style/sources/geojson_source.hpp>
#include <mln/style/style.hpp>
#include <mln/util/client_options.hpp>
#include <mln/util/run_loop.hpp>
#include <mln/util/timer.hpp>
#include <mln/util/unitbezier.hpp>
#ifdef MLIVI_WITH_GLTF
#include <gltf_layer.hpp>
#endif

#include <array>
#include <cstdio>
#include <cstdlib>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <functional>
#include <memory>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <algorithm>
#include <cstddef>
#include <cstring>
#include <thread>

namespace {

thread_local std::string g_last_error;

// MAPLIBRE_IVI_DEBUG=1 logs the first frames of the texture hand-off.
bool DebugEnabled() {
  static const bool enabled = [] {
    const char* v = getenv("MAPLIBRE_IVI_DEBUG");
    return v != nullptr && v[0] != '\0' && v[0] != '0';
  }();
  return enabled;
}
std::atomic<int> g_debug_budget{200};
#define MLIVI_DEBUG(...)                                         \
  do {                                                           \
    if (DebugEnabled() && g_debug_budget.fetch_sub(1) > 0) {     \
      fprintf(stderr, "[maplibre_ivi] " __VA_ARGS__);            \
      fputc('\n', stderr);                                       \
    }                                                            \
  } while (0)

void SetError(std::string message) { g_last_error = std::move(message); }

// Runs fn on ivi-homescreen's platform thread and waits for it. Inline when
// already there (posting and waiting would deadlock).
bool RunOnPlatformThread(const std::function<void()>& fn) {
  if (ihs_pv_is_platform_thread != nullptr && ihs_pv_is_platform_thread()) {
    fn();
    return true;
  }
  if (ihs_pv_post_platform_task == nullptr) {
    SetError("libihs_shared has no ihs_pv_post_platform_task (ABI too old)");
    return false;
  }
  struct Task {
    std::function<void()> fn;
    std::mutex mutex;
    std::condition_variable cv;
    bool done = false;
  };
  // Shared ownership: a task dropped at engine shutdown never runs, and the
  // waiter gives up after a timeout, so neither side may free it alone.
  auto task = std::make_shared<Task>();
  task->fn = fn;
  auto* holder = new std::shared_ptr<Task>(task);
  int rc = ihs_pv_post_platform_task(
      [](void* user_data) noexcept {
        auto* h = static_cast<std::shared_ptr<Task>*>(user_data);
        auto t = *h;
        delete h;
        t->fn();
        std::lock_guard<std::mutex> lock(t->mutex);
        t->done = true;
        t->cv.notify_all();
      },
      holder);
  if (rc != IHS_PV_OK) {
    delete holder;
    SetError("ihs_pv_post_platform_task failed: " + std::to_string(rc));
    return false;
  }
  std::unique_lock<std::mutex> lock(task->mutex);
  if (!task->cv.wait_for(lock, std::chrono::seconds(10),
                         [&] { return task->done; })) {
    SetError("timed out waiting for the platform thread");
    return false;
  }
  return true;
}

constexpr size_t kBufferCount = 3;
constexpr auto kMinFrameInterval = std::chrono::milliseconds(16);

// MAPLIBRE_IVI_STATS=1 logs frames per second and render times every 5 s.
bool StatsEnabled() {
  static const bool enabled = [] {
    const char* v = getenv("MAPLIBRE_IVI_STATS");
    return v != nullptr && v[0] == '1';
  }();
  return enabled;
}

// One render target: a texture the engine samples, with a framebuffer and a
// depth-stencil buffer for MapLibre.
struct Buffer {
  GLuint texture = 0;
  GLuint framebuffer = 0;
  GLuint depth_stencil = 0;
  mln::Size size;           // physical pixels
  int engine_holds = 0;     // handed to the engine, release not yet seen
  // Stable memory for the descriptor and name handed to the engine.
  GLuint handle = 0;
  FlutterDesktopGpuSurfaceDescriptor descriptor{};
};

class Map;

// What the engine's per-frame callback and release callbacks touch, shared
// between the map thread and the raster thread.
//
// Owned through shared_ptr by the map, by the texture registration (until the
// engine confirms the unregistration) and by each frame the engine holds, so
// a late engine callback never touches freed memory.
struct SharedFrames {
  std::mutex mutex;
  std::condition_variable released;  // an engine hold ended
  std::array<Buffer, kBufferCount> buffers;
  int front = -1;  // last finished buffer, or -1
};

struct ReleaseContext {
  std::shared_ptr<SharedFrames> frames;
  int index;
};

class Backend final : public mln::gl::RendererBackend,
                      public mln::gfx::Renderable {
 public:
  Backend(EGLDisplay display, EGLContext context, EGLSurface surface,
          mln::Size physical_size, SharedFrames& frames,
          std::function<void()> frame_ready);
  ~Backend() override;

  mln::gfx::Renderable& getDefaultRenderable() override { return *this; }

  void SetPhysicalSize(mln::Size size) { setRenderableSize(size); }

  // Before a frame, outside MapLibre's rendering: picks the buffer to draw
  // into and (re)allocates it, so raw GL calls never happen mid-frame.
  // False when every free buffer is still held by the engine: skip the frame.
  bool PrepareFrame();

  // Called by the renderable resource.
  void Bind();
  void Swap();

  void DeleteBuffers();

 protected:
  void activate() override {
    eglMakeCurrent(display_, surface_, surface_, context_);
  }
  void deactivate() override {}
  mln::gl::ProcAddress getExtensionFunctionPointer(const char* name) override {
    return reinterpret_cast<mln::gl::ProcAddress>(eglGetProcAddress(name));
  }
  void updateAssumedState() override {
    // Only the framebuffer binding is unknown here. Do not assume a viewport:
    // a surfaceless context starts with a 0x0 one, and a wrong assumption
    // makes MapLibre skip glViewport, so every draw lands on zero pixels.
    assumeFramebufferBinding(ImplicitFramebufferBinding);
  }

 private:
  void EnsureStorage(Buffer& buffer);

  EGLDisplay display_;
  EGLContext context_;
  EGLSurface surface_;
  SharedFrames& frames_;
  std::function<void()> frame_ready_;
  int back_ = -1;
};

class Resource final : public mln::gl::RenderableResource {
 public:
  explicit Resource(Backend& backend) : backend_(backend) {}
  void bind() override { backend_.Bind(); }
  void swap() override { backend_.Swap(); }

 private:
  Backend& backend_;
};

Backend::Backend(EGLDisplay display, EGLContext context, EGLSurface surface,
                 mln::Size physical_size, SharedFrames& frames,
                 std::function<void()> frame_ready)
    : mln::gl::RendererBackend(mln::gfx::ContextMode::Unique),
      mln::gfx::Renderable(physical_size, std::make_unique<Resource>(*this)),
      display_(display),
      context_(context),
      surface_(surface),
      frames_(frames),
      frame_ready_(std::move(frame_ready)) {}

Backend::~Backend() = default;

void Backend::EnsureStorage(Buffer& buffer) {
  const mln::Size size = getSize();
  if (buffer.texture != 0 && buffer.size == size) return;
  if (buffer.texture == 0) {
    glGenTextures(1, &buffer.texture);
    glGenFramebuffers(1, &buffer.framebuffer);
    glGenRenderbuffers(1, &buffer.depth_stencil);
  }
  glBindTexture(GL_TEXTURE_2D, buffer.texture);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, size.width, size.height, 0, GL_RGBA,
               GL_UNSIGNED_BYTE, nullptr);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  glBindRenderbuffer(GL_RENDERBUFFER, buffer.depth_stencil);
  glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8, size.width,
                        size.height);
  glBindFramebuffer(GL_FRAMEBUFFER, buffer.framebuffer);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D,
                         buffer.texture, 0);
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT,
                            GL_RENDERBUFFER, buffer.depth_stencil);
  if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
    fprintf(stderr, "[maplibre_ivi] framebuffer incomplete: 0x%x\n",
            glCheckFramebufferStatus(GL_FRAMEBUFFER));
  }
  MLIVI_DEBUG("buffer texture %u allocated %ux%u", buffer.texture, size.width,
              size.height);
  buffer.size = size;
  // We changed GL state behind MapLibre's back.
  getContext().setDirtyState();
}

bool Backend::PrepareFrame() {
  {
    std::lock_guard<std::mutex> lock(frames_.mutex);
    back_ = -1;
    for (int i = 0; i < static_cast<int>(kBufferCount); ++i) {
      const Buffer& b = frames_.buffers[i];
      if (i != frames_.front && b.engine_holds == 0) {
        back_ = i;
        break;
      }
    }
  }
  // Never draw into (or reallocate) a texture the engine may be sampling.
  if (back_ < 0) return false;
  EnsureStorage(frames_.buffers[back_]);
  return true;
}

void Backend::Bind() {
  if (back_ < 0) return;
  setFramebufferBinding(frames_.buffers[back_].framebuffer);
  setScissorTest(0, 0, 0, 0);  // off, as MapLibre's own offscreen backend does
  setViewport(0, 0, getSize());
}

void Backend::Swap() {
  if (back_ < 0) return;
  // Everything must be finished before the engine samples it (contract of
  // kFlutterDesktopGpuSurfaceTypeGlTexture2DPerFrame).
  glFinish();
  {
    std::lock_guard<std::mutex> lock(frames_.mutex);
    frames_.front = back_;
  }
  MLIVI_DEBUG("frame finished in buffer %d", back_);
  back_ = -1;
  frame_ready_();
}

void Backend::DeleteBuffers() {
  std::unique_lock<std::mutex> lock(frames_.mutex);
  frames_.front = -1;  // the engine gets no more frames
  // Give the engine a moment to release what it holds.
  frames_.released.wait_for(lock, std::chrono::seconds(1), [this] {
    for (const Buffer& b : frames_.buffers) {
      if (b.engine_holds > 0) return false;
    }
    return true;
  });
  for (Buffer& b : frames_.buffers) {
    if (b.texture == 0) continue;
    glDeleteFramebuffers(1, &b.framebuffer);
    glDeleteRenderbuffers(1, &b.depth_stencil);
    if (b.engine_holds == 0) {
      glDeleteTextures(1, &b.texture);
    } else {
      // Still sampled: leak the texture rather than pull it from under the
      // engine. Only happens if the engine never releases it.
      fprintf(stderr, "[maplibre_ivi] texture %u still held at teardown\n",
              b.texture);
    }
    b.texture = b.framebuffer = b.depth_stencil = 0;
    b.size = {};
  }
}

// Logs map events with MAPLIBRE_IVI_DEBUG=1, and calls style_loaded (on the
// map thread) each time a style has loaded.
class DebugObserver final : public mln::MapObserver {
 public:
  std::function<void()> style_loaded;
  // Called on the map thread whenever the camera may have moved.
  std::function<void()> camera_changed;

  void onCameraIsChanging() override {
    if (camera_changed) camera_changed();
  }
  void onCameraDidChange(CameraChangeMode) override {
    if (camera_changed) camera_changed();
  }

  void onDidFinishLoadingStyle() override {
    MLIVI_DEBUG("style loaded");
    if (style_loaded) style_loaded();
  }
  void onDidFailLoadingMap(mln::MapLoadError, const std::string& msg) override {
    fprintf(stderr, "[maplibre_ivi] map failed to load: %s\n", msg.c_str());
  }
  void onDidFinishLoadingMap() override { MLIVI_DEBUG("map loaded"); }
  void onDidBecomeIdle() override { MLIVI_DEBUG("map idle"); }
  void onShaderCompileFailed(mln::shaders::BuiltIn, mln::gfx::Backend::Type,
                             const std::string& msg) override {
    fprintf(stderr, "[maplibre_ivi] shader failed: %s\n", msg.c_str());
  }
  void onRenderError(std::exception_ptr e) override {
    try {
      if (e) std::rethrow_exception(e);
    } catch (const std::exception& ex) {
      fprintf(stderr, "[maplibre_ivi] render error: %s\n", ex.what());
    } catch (...) {
      fprintf(stderr, "[maplibre_ivi] render error\n");
    }
  }
  // Called on the map thread after each frame.
  std::function<void()> frame_rendered;

  void onDidFinishRenderingFrame(const RenderFrameStatus& status) override {
    if (frame_rendered) frame_rendered();
    MLIVI_DEBUG("frame rendered: needsRepaint=%d placementChanged=%d",
                status.needsRepaint, status.placementChanged);
  }
};

class Frontend final : public mln::RendererFrontend {
 public:
  Frontend(Backend& backend, float pixel_ratio)
      : backend_(backend),
        renderer_(std::make_unique<mln::Renderer>(backend, pixel_ratio)) {}
  ~Frontend() override { reset(); }

  void reset() override {
    if (!renderer_) return;
    mln::gfx::BackendScope guard{backend_,
                                 mln::gfx::BackendScope::ScopeType::Implicit};
    renderer_.reset();
  }
  void setObserver(mln::RendererObserver& observer) override {
    if (renderer_) renderer_->setObserver(&observer);
  }
  void update(std::shared_ptr<mln::UpdateParameters> params) override {
    params_ = std::move(params);
    ScheduleRender();
  }
  const mln::TaggedScheduler& getThreadPool() const override {
    return backend_.getThreadPool();
  }

  void ScheduleRender() {
    if (scheduled_) return;
    scheduled_ = true;
    const auto now = std::chrono::steady_clock::now();
    const auto wait = last_render_ + kMinFrameInterval > now
                          ? last_render_ + kMinFrameInterval - now
                          : std::chrono::steady_clock::duration::zero();
    timer_.start(std::chrono::duration_cast<mln::Duration>(wait),
                 mln::Duration::zero(), [this] { Render(); });
  }

 private:
  void Render() {
    scheduled_ = false;
    if (!renderer_ || !params_) return;
    last_render_ = std::chrono::steady_clock::now();
    mln::gfx::BackendScope guard{backend_,
                                 mln::gfx::BackendScope::ScopeType::Implicit};
    if (!backend_.PrepareFrame()) {
      ScheduleRender();  // try again once the engine released a buffer
      return;
    }
    auto params = params_;  // render() may call update() and replace params_
    const auto start = std::chrono::steady_clock::now();
    renderer_->render(params);
    if (StatsEnabled()) CountFrame(start);
  }

  void CountFrame(std::chrono::steady_clock::time_point start) {
    const auto end = std::chrono::steady_clock::now();
    const double ms =
        std::chrono::duration<double, std::milli>(end - start).count();
    if (stats_frames_ == 0) stats_start_ = start;
    stats_frames_++;
    stats_total_ms_ += ms;
    stats_max_ms_ = std::max(stats_max_ms_, ms);
    const double seconds =
        std::chrono::duration<double>(end - stats_start_).count();
    if (seconds < 5) return;
    fprintf(stderr,
            "[maplibre_ivi] %.1f fps, render %.1f ms average, %.1f ms max\n",
            stats_frames_ / seconds, stats_total_ms_ / stats_frames_,
            stats_max_ms_);
    {
      const auto& g = backend_.getContext().renderingStats();
      using ll = long long;  // field types may change upstream
      fprintf(stderr,
              "[maplibre_ivi] gl buffers %lld (vertex %lld, index %lld, "
              "uniform %lld), textures %lld, mem vertex %lld KB, index %lld "
              "KB, buffers %lld KB, textures %lld KB\n",
              ll(g.numBuffers), ll(g.numVertexBuffers), ll(g.numIndexBuffers),
              ll(g.numUniformBuffers), ll(g.numActiveTextures),
              ll(g.memVertexBuffers) / 1024, ll(g.memIndexBuffers) / 1024,
              ll(g.memBuffers) / 1024, ll(g.memTextures) / 1024);
    }
    stats_frames_ = 0;
    stats_total_ms_ = 0;
    stats_max_ms_ = 0;
  }

  Backend& backend_;
  std::unique_ptr<mln::Renderer> renderer_;
  std::shared_ptr<mln::UpdateParameters> params_;
  mln::util::Timer timer_;
  bool scheduled_ = false;
  std::chrono::steady_clock::time_point last_render_{};
  std::chrono::steady_clock::time_point stats_start_{};
  int stats_frames_ = 0;
  double stats_total_ms_ = 0;
  double stats_max_ms_ = 0;
};

}  // namespace

struct MlIviMap {
  // Set on the platform thread at creation.
  FlutterDesktopTextureRegistrarRef registrar = nullptr;
  int64_t texture_id = -1;
  EGLDisplay display = EGL_NO_DISPLAY;
  EGLConfig config = nullptr;
  EGLContext share_context = EGL_NO_CONTEXT;

  std::shared_ptr<SharedFrames> frames = std::make_shared<SharedFrames>();
  // The engine's user_data: owns a reference to frames until the engine
  // confirms the unregistration (or forever, if it never does).
  std::shared_ptr<SharedFrames>* registration = nullptr;
  float pixel_ratio = 1.0f;  // fixed at creation, like MapLibre's renderer
  FlutterDesktopTextureInfo texture_info{};

  // Map thread and what lives on it.
  std::thread thread;
  mln::util::RunLoop* loop = nullptr;
  std::mutex start_mutex;
  std::condition_variable start_cv;
  bool started = false;
  bool start_ok = false;
  std::string start_error;

  std::unique_ptr<Backend> backend;
  std::unique_ptr<Frontend> frontend;
  DebugObserver observer;
  std::unique_ptr<mln::Map> map;
  EGLContext context = EGL_NO_CONTEXT;
  EGLSurface surface = EGL_NO_SURFACE;

  // GeoJSON set by the app, by source id (map thread only). Applied again
  // after each style load, so the data survives a style change.
  std::map<std::string, mln::GeoJSON> geojson;

  // Puts the data of source id into the style, if the style has a GeoJSON
  // source of that id (map thread only).
  void ApplyGeoJson(const std::string& id) {
    auto it = geojson.find(id);
    if (it == geojson.end() || !map) return;
    mln::style::Source* source = map->getStyle().getSource(id);
    if (source == nullptr) return;
    if (auto* g = source->as<mln::style::GeoJSONSource>()) g->setGeoJSON(it->second);
  }

  // A point the app follows on screen (mlivi_map_track_point), map thread
  // only; projected after each camera change into tracked_screen.
  std::optional<mln::LatLng> tracked;
  // Calls to mlivi_map_track_point so far (any thread), and the one the
  // map thread has taken up (map thread only).
  std::atomic<uint64_t> track_requests{0};
  uint64_t track_request = 0;
  std::mutex tracked_mutex;
  std::array<double, 4> tracked_screen{};  // x, y, bearing, pitch
  bool tracked_visible = false;
  uint64_t tracked_for = 0;  // the request tracked_screen answers

#ifdef MLIVI_WITH_TERRAIN
  // mlivi_map_set_tunnels.
  struct Tunnel {
    std::vector<mln::LatLng> line;
    // The ground at the two entrances, once known: in a long tunnel the
    // tiles of one or both may no longer be loaded.
    std::optional<double> from, to;
  };
  std::vector<Tunnel> tunnels;

  // The height of the road at a point in a tunnel: between the ground at its
  // two entrances. Nothing outside of tunnels.
  std::optional<double> TunnelFloor(const mln::LatLng& point) const {
    // Metres to either side of the line. The camera looks straight ahead,
    // so in a curved tunnel at a point beside it.
    constexpr double kWidth = 30;
    constexpr double kLat = 111320;
    const double k_lon = kLat * std::cos(point.latitude() * 3.14159265358979323846 / 180);
    for (const Tunnel& tunnel : tunnels) {
      const auto& line = tunnel.line;
      double length = 0;       // of the line so far
      double along = -1;       // where the point is on it
      double nearest = kWidth;
      for (size_t i = 1; i < line.size(); ++i) {
        // Metres east and north of the point.
        const double ax = (line[i - 1].longitude() - point.longitude()) * k_lon;
        const double ay = (line[i - 1].latitude() - point.latitude()) * kLat;
        const double dx = (line[i].longitude() - line[i - 1].longitude()) * k_lon;
        const double dy = (line[i].latitude() - line[i - 1].latitude()) * kLat;
        const double d = std::hypot(dx, dy);
        if (d == 0) continue;
        const double t = -(ax * dx + ay * dy) / (d * d);
        // Beside the segment; past the entrances it is open road.
        if (t >= 0 && t <= 1) {
          const double off = std::hypot(ax + t * dx, ay + t * dy);
          if (off < nearest) {
            nearest = off;
            along = length + t * d;
          }
        }
        length += d;
      }
      if (along < 0) continue;
      if (tunnel.from && tunnel.to) {
        return *tunnel.from + (*tunnel.to - *tunnel.from) * along / length;
      }
    }
    return std::nullopt;
  }

  // Notes the heights of the entrances whose tiles are loaded: any for a
  // start, later only near the point looked at. From further away the tiles
  // are coarser, and the floor would shift under a car in the tunnel.
  void MeasureTunnels(const mln::LatLng& target) {
    constexpr double kNear = 300;  // metres
    const auto measure = [&](const mln::LatLng& entrance,
                             std::optional<double>& height) {
      const double north = (entrance.latitude() - target.latitude()) * 111320;
      const double east = (entrance.longitude() - target.longitude()) * 111320 *
                          std::cos(target.latitude() * 3.14159265358979323846 / 180);
      if (height && std::hypot(north, east) > kNear) return;
      if (const auto h = map->getTerrainElevation(entrance)) height = h;
    };
    for (Tunnel& tunnel : tunnels) {
      measure(tunnel.line.front(), tunnel.from);
      measure(tunnel.line.back(), tunnel.to);
    }
  }
#endif

  // The camera is moved some other way than by mlivi_map_look_at.
  void EndLook() {
#ifdef MLIVI_WITH_TERRAIN
    look.reset();
    ease_until = {};
#endif
  }

  // Moves the camera, at once or over a duration, to a view whose centre lies
  // on the ground (map thread only).
  void MoveTo(mln::CameraOptions camera, std::optional<mln::Duration> duration) {
    EndLook();
#ifdef MLIVI_WITH_TERRAIN
    if (map->getStyle().getTerrain() == nullptr) {
      camera.withCenterAltitude(0);
    } else if (const auto height = map->getTerrainElevation(*camera.center)) {
      camera.withCenterAltitude(*height);
    }  // else its tiles are not there: the height stays as it is
#endif
    if (!duration) {
      map->jumpTo(camera);
      return;
    }
#ifdef MLIVI_WITH_TERRAIN
    if (map->getStyle().getTerrain() != nullptr) {
      raised_view = camera;
      ease_until = std::chrono::steady_clock::now() + *duration;
    }
#endif
    mln::AnimationOptions animation{*duration};
    animation.easing.emplace(0, 0, 1, 1);  // linear
    map->easeTo(camera, animation);
  }

#ifdef MLIVI_WITH_TERRAIN
  // The last view over 3D terrain, or the one the camera is on its way to.
  std::optional<mln::CameraOptions> raised_view;
  std::chrono::steady_clock::time_point ease_until;

  void NoteRaisedView() {
    if (map->getStyle().getTerrain() == nullptr ||
        std::chrono::steady_clock::now() < ease_until) {
      return;
    }
    raised_view = map->getCameraOptions();
  }

  // A style has loaded. If it is flat and the last one was not, MapLibre has
  // kept the eye where it was, up to kilometres above the flat map, and slid
  // the centre along the line of sight: show the same place as before.
  void LowerView() {
    if (map->getStyle().getTerrain() != nullptr || !raised_view) return;
    map->jumpTo(raised_view->withCenterAltitude(0));
    raised_view.reset();
    ease_until = {};
  }
#endif

#ifdef MLIVI_WITH_TERRAIN
  // Height of the road or ground at a point, metres; nothing while its tiles
  // are not there (map thread only).
  std::optional<double> Ground(const mln::LatLng& point) const {
    if (const auto floor = TunnelFloor(point)) return floor;
    return map->getTerrainElevation(point);
  }
#endif

  // Height of the ground, over a tunnel the hill above; 0 without 3D terrain
  // or while its tiles are not there (map thread only).
  double Surface(const mln::LatLng& point) const {
#ifdef MLIVI_WITH_TERRAIN
    return map->getTerrainElevation(point).value_or(0);
#else
    (void)point;
    return 0;
#endif
  }

  // The ground under the eye and under the point looked at, smoothed over
  // time: in a bend the eye, behind the car, passes over the slope beside
  // the road, and the view must not jump there. Map thread only.
  std::optional<std::array<double, 2>> ground;
  std::chrono::steady_clock::time_point ground_at;

#ifdef MLIVI_WITH_TERRAIN
  mln::Color haze;            // mlivi_map_set_haze
  float haze_distance = 0;    // metres

  // mlivi_map_look_at over 3D terrain (map thread only). The view keeps its
  // shape and is laid along the slope: the eye is above the ground under it,
  // the point looked at lies on the ground.
  struct Look {
    mln::LatLng eye;
    double up;
    mln::LatLng target;
  };
  // The last one, until another call moves the camera. Kept over a flat
  // style too: the terrain may come later, with the car parked.
  std::optional<Look> look;
  std::chrono::steady_clock::time_point look_at;  // when the app asked
  int settles = 0;                                // since then
  double eye_height = 0;                          // as last set, metres
  std::unique_ptr<mln::util::Timer> settle_timer;
  bool settle_pending = false;

  // The app stops calling when the car stands, but tiles still arrive, and
  // with them the ground, and the smoothing may be half done: some time
  // after a frame without a new call, look again if the ground differs.
  // That makes a new frame, and so on until it fits.
  void SettleLater() {
    if (settle_pending || !look || map->getStyle().getTerrain() == nullptr) return;
    settle_pending = true;
    if (!settle_timer) settle_timer = std::make_unique<mln::util::Timer>();
    settle_timer->start(mln::Milliseconds(200), mln::Duration::zero(), [this] {
      settle_pending = false;
      if (!look || map->getStyle().getTerrain() == nullptr) return;
      if (std::chrono::steady_clock::now() - look_at <
          std::chrono::milliseconds(200)) {
        SettleLater();  // the app is still at it
        return;
      }
      // The heights are those of the tiles drawn, which depend on the
      // camera: two could take turns for ever.
      constexpr int kMaxSettles = 100;
      if (settles >= kMaxSettles || Settled()) return;
      ++settles;
      LookAtOnTerrain(*look);
    });
  }

  // Whether the camera is where the ground known now puts it, to half a
  // metre.
  bool Settled() {
    if (!ground) return false;
    MeasureTunnels(look->target);
    const double eye = Ground(look->eye).value_or((*ground)[0]);
    const double target = Ground(look->target).value_or((*ground)[1]);
    return std::abs(eye - (*ground)[0]) < 0.5 &&
           std::abs(target - (*ground)[1]) < 0.5 &&
           std::abs(EyeHeight(*look) - eye_height) < 0.5;
  }

  // Never in the ground, also not in the hill over a tunnel.
  double EyeHeight(const Look& to) const {
    const double surface =
        map->getTerrainElevation(to.eye).value_or((*ground)[0]);
    return std::max((*ground)[0] + to.up, surface + std::min(to.up, 3.0));
  }

  void LookAtOnTerrain(const Look& to) {
    const mln::LatLng eye = to.eye;
    const mln::LatLng target = to.target;
    MeasureTunnels(target);
    // Where the ground isn't known, or no longer, the last height holds.
    const std::array<double, 2> now{
        Ground(eye).value_or(ground ? (*ground)[0] : 0),
        Ground(target).value_or(ground ? (*ground)[1] : 0)};
    const auto t = std::chrono::steady_clock::now();
    const double dt = std::chrono::duration<double>(t - ground_at).count();
    ground_at = t;
    // Start afresh after a pause or a jump to another place.
    if (!ground || dt > 2 || std::abs(now[1] - (*ground)[1]) > 60) {
      ground = now;
    } else {
      const double k = 1 - std::exp(-dt / 0.5);
      for (size_t i = 0; i < 2; ++i) (*ground)[i] += (now[i] - (*ground)[i]) * k;
    }
    eye_height = EyeHeight(to);
    constexpr double kRad = 3.14159265358979323846 / 180;
    const double metres_per_degree = 111320;
    const double cos_lat = std::cos(target.latitude() * kRad);
    const double north = (target.latitude() - eye.latitude()) * metres_per_degree;
    const double east =
        (target.longitude() - eye.longitude()) * metres_per_degree * cos_lat;
    const double flat = std::hypot(north, east);
    // Not so low that the view exceeds 84 degrees: MapLibre holds the tilt
    // at 85, and the eye would move.
    const double rise =
        std::max(eye_height - (*ground)[1], flat / std::tan(84 * kRad));
    const double distance = std::hypot(flat, rise);
    if (!(distance > 0.1)) return;  // the eye at the point looked at
    // MapLibre's zoom for a camera at that distance from its centre.
    const double height = map->getMapOptions().size().height;
    const double fov = 0.6435011087932844;  // radians, MapLibre's default
    const double pixels = height / 2 / std::tan(fov / 2);
    const double world = 2 * 3.14159265358979323846 * 6378137 * cos_lat;
    const double zoom = std::log2(world * pixels / (distance * 512));
    map->jumpTo(mln::CameraOptions()
                    .withCenter(target)
                    .withCenterAltitude((*ground)[1])
                    .withZoom(zoom)
                    .withBearing(std::atan2(east, north) / kRad)
                    .withPitch(std::atan2(flat, rise) / kRad));
    // MapLibre takes the reach in distances to the centre, above 1.
    map->setTerrainHaze(
        haze, haze_distance > 0
                  ? static_cast<float>(std::clamp(haze_distance / distance, 1.1, 1000.0))
                  : 0.0f);
  }
#endif

  // Whether a point on the ground is in front of the camera (map thread
  // only). A point behind it still projects, to a mirrored place on screen,
  // and unprojecting that place leads back to it: test the side directly,
  // against the camera's forward vector in its world (mercator) units.
  bool InFront(const mln::LatLng& point) const {
    const mln::FreeCameraOptions camera = map->getFreeCameraOptions();
    if (!camera.position || !camera.orientation) return false;
    const mln::vec3& eye = *camera.position;
    const mln::vec4& q = *camera.orientation;  // x, y, z, w
    // The default forward (0, 0, -1), turned by q.
    const double fx = -2 * (q[0] * q[2] + q[3] * q[1]);
    const double fy = -2 * (q[1] * q[2] - q[3] * q[0]);
    const double fz = -(1 - 2 * (q[0] * q[0] + q[1] * q[1]));
    constexpr double kPi = 3.14159265358979323846;
    const double x = (point.longitude() + 180) / 360;
    const double sin_lat = std::sin(point.latitude() * kPi / 180);
    const double y =
        0.5 - std::log((1 + sin_lat) / (1 - sin_lat)) / (4 * kPi);
    const double z = Surface(point) / (2 * kPi * 6378137 *
                                      std::cos(point.latitude() * kPi / 180));
    return (x - eye[0]) * fx + (y - eye[1]) * fy + (z - eye[2]) * fz > 0;
  }

  // Projects the tracked point with the current camera (map thread only).
  void ProjectTracked() {
    if (!map) return;
    std::array<double, 4> screen{};
    bool visible = false;
    if (tracked) {
#ifdef MLIVI_WITH_TERRAIN
      const mln::ScreenCoordinate p = map->pixelForLatLngOnTerrain(*tracked);
#else
      const mln::ScreenCoordinate p = map->pixelForLatLng(*tracked);
#endif
      const mln::CameraOptions camera = map->getCameraOptions();
      screen = {p.x, p.y, camera.bearing.value_or(0),
                camera.pitch.value_or(0)};
      visible = std::isfinite(p.x) && std::isfinite(p.y) && InFront(*tracked);
    }
    std::lock_guard<std::mutex> lock(tracked_mutex);
    tracked_screen = screen;
    tracked_visible = visible;
    tracked_for = track_request;
  }

  // Posts fn to the map thread.
  template <typename Fn>
  void Post(Fn&& fn) {
    if (loop != nullptr) loop->invoke(std::forward<Fn>(fn));
  }
};

namespace {

// The engine's per-frame callback (raster thread).
const FlutterDesktopGpuSurfaceDescriptor* ObtainDescriptor(size_t /*width*/,
                                                           size_t /*height*/,
                                                           void* user_data) noexcept {
  const auto& frames = *static_cast<std::shared_ptr<SharedFrames>*>(user_data);
  std::lock_guard<std::mutex> lock(frames->mutex);
  MLIVI_DEBUG("engine asks for a frame (front=%d)", frames->front);
  if (frames->front < 0) return nullptr;
  Buffer& b = frames->buffers[frames->front];
  if (b.texture == 0) return nullptr;
  b.engine_holds += 1;
  b.handle = b.texture;
  auto* release = new ReleaseContext{frames, frames->front};
  b.descriptor = FlutterDesktopGpuSurfaceDescriptor{};
  b.descriptor.struct_size = sizeof(FlutterDesktopGpuSurfaceDescriptor);
  b.descriptor.handle = &b.handle;
  b.descriptor.width = b.size.width;
  b.descriptor.height = b.size.height;
  b.descriptor.visible_width = b.size.width;
  b.descriptor.visible_height = b.size.height;
  b.descriptor.format = kFlutterDesktopPixelFormatRGBA8888;
  b.descriptor.release_callback = [](void* ctx) noexcept {
    auto* r = static_cast<ReleaseContext*>(ctx);
    {
      std::lock_guard<std::mutex> l(r->frames->mutex);
      r->frames->buffers[r->index].engine_holds -= 1;
    }
    r->frames->released.notify_all();
    delete r;
  };
  b.descriptor.release_context = release;
  return &b.descriptor;
}

// Unregisters the texture. The engine's completion callback frees the
// registration's reference to the frames. Waits for it (bounded) unless
// called on the platform thread, where the callback may need that thread.
void Unregister(FlutterDesktopTextureRegistrarRef registrar, int64_t texture_id,
                std::shared_ptr<SharedFrames>* registration) {
  struct Done {
    std::mutex mutex;
    std::condition_variable cv;
    bool done = false;
    std::shared_ptr<SharedFrames>* registration;
  };
  auto done = std::make_shared<Done>();
  done->registration = registration;
  auto* holder = new std::shared_ptr<Done>(done);
  const bool on_platform =
      ihs_pv_is_platform_thread != nullptr && ihs_pv_is_platform_thread();
  // Captures values only: the caller may be gone when this runs.
  const bool ran = RunOnPlatformThread([registrar, texture_id, holder] {
    FlutterDesktopTextureRegistrarUnregisterExternalTexture(
        registrar, texture_id,
        [](void* ctx) noexcept {
          auto* h = static_cast<std::shared_ptr<Done>*>(ctx);
          auto d = *h;
          delete h;
          delete d->registration;
          std::lock_guard<std::mutex> lock(d->mutex);
          d->done = true;
          d->cv.notify_all();
        },
        holder);
  });
  // If it did not run, holder and the registration leak on purpose: the task
  // may still run later and needs them.
  if (!ran || on_platform) return;
  std::unique_lock<std::mutex> lock(done->mutex);
  done->cv.wait_for(lock, std::chrono::seconds(5), [&] { return done->done; });
}

void MapThread(MlIviMap* m, MlIviMapOptions options, std::string style_url,
               std::string cache_path) {
  auto fail = [m](std::string error) {
    std::lock_guard<std::mutex> lock(m->start_mutex);
    m->start_error = std::move(error);
    m->started = true;
    m->start_ok = false;
    m->start_cv.notify_all();
  };

  // A GLES 3 context in the shell's share group, so the engine can sample
  // our textures.
  const EGLint context_attribs[] = {EGL_CONTEXT_MAJOR_VERSION, 3, EGL_NONE};
  m->context = eglCreateContext(m->display, m->config, m->share_context,
                                context_attribs);
  if (m->context == EGL_NO_CONTEXT) {
    fail("eglCreateContext failed: " + std::to_string(eglGetError()));
    return;
  }
  // Surfaceless if the driver allows it, else a 1x1 pbuffer.
  if (eglMakeCurrent(m->display, EGL_NO_SURFACE, EGL_NO_SURFACE, m->context) !=
      EGL_TRUE) {
    const EGLint pbuffer_attribs[] = {EGL_WIDTH, 1, EGL_HEIGHT, 1, EGL_NONE};
    m->surface = eglCreatePbufferSurface(m->display, m->config, pbuffer_attribs);
    if (m->surface == EGL_NO_SURFACE ||
        eglMakeCurrent(m->display, m->surface, m->surface, m->context) !=
            EGL_TRUE) {
      const EGLint error = eglGetError();
      if (m->surface != EGL_NO_SURFACE) eglDestroySurface(m->display, m->surface);
      m->surface = EGL_NO_SURFACE;
      eglDestroyContext(m->display, m->context);
      m->context = EGL_NO_CONTEXT;
      fail("eglMakeCurrent failed: " + std::to_string(error));
      return;
    }
  }

  mln::util::RunLoop loop;
  m->loop = &loop;
  MLIVI_DEBUG("options: %ux%u ratio=%.2f lat=%f lon=%f zoom=%f bearing=%f pitch=%f style=%s",
              options.width, options.height, options.pixel_ratio, options.latitude,
              options.longitude, options.zoom, options.bearing, options.pitch,
              style_url.c_str());

  const float ratio = m->pixel_ratio;
  const mln::Size logical{options.width, options.height};
  const mln::Size physical{
      static_cast<uint32_t>(std::lround(options.width * ratio)),
      static_cast<uint32_t>(std::lround(options.height * ratio))};

  m->backend = std::make_unique<Backend>(
      m->display, m->context, m->surface, physical, *m->frames, [m] {
        const bool ok =
            FlutterDesktopTextureRegistrarMarkExternalTextureFrameAvailable(
                m->registrar, m->texture_id);
        MLIVI_DEBUG("frame marked available: %s", ok ? "ok" : "refused");
      });
  m->frontend = std::make_unique<Frontend>(*m->backend, ratio);

  mln::ResourceOptions resource_options;
  if (!cache_path.empty()) resource_options.withCachePath(cache_path);
  m->observer.style_loaded = [m] {
    for (const auto& entry : m->geojson) m->ApplyGeoJson(entry.first);
#ifdef MLIVI_WITH_TERRAIN
    m->LowerView();
#endif
  };
  m->observer.camera_changed = [m] {
#ifdef MLIVI_WITH_TERRAIN
    if (m->map) m->NoteRaisedView();
#endif
    m->ProjectTracked();
  };
#ifdef MLIVI_WITH_TERRAIN
  m->observer.frame_rendered = [m] {
    // The ground may have moved under the tracked point.
    m->ProjectTracked();
    m->SettleLater();
  };
#endif
  m->map = std::make_unique<mln::Map>(
      *m->frontend, m->observer,
      mln::MapOptions().withSize(logical).withPixelRatio(ratio),
      resource_options);
  // Up to 85 degrees of tilt (MapLibre's default stops at 60), for a view
  // from the driver's seat.
  // 85°: the example's chase camera (DriverCamera) looks at the road at
  // about 80°; lower this and its eye, and the drawn car, move.
  m->map->setBounds(mln::BoundOptions().withMaxPitch(85));
  m->map->jumpTo(mln::CameraOptions()
                     .withCenter(mln::LatLng{options.latitude, options.longitude})
                     .withZoom(options.zoom)
                     .withBearing(options.bearing)
                     .withPitch(options.pitch));
  // Test switches: MAPLIBRE_IVI_STYLE overrides the style,
  // MAPLIBRE_IVI_TILE_BORDERS=1 draws MapLibre's tile borders.
  if (const char* v = getenv("MAPLIBRE_IVI_STYLE"); v != nullptr && v[0]) {
    style_url = v;
  }
  if (const char* v = getenv("MAPLIBRE_IVI_TILE_BORDERS"); v != nullptr && v[0] == '1') {
    m->map->setDebug(mln::MapDebugOptions::TileBorders);
  }
  if (options.tile_lod_mode == 1) {
    m->map->setTileLodMode(mln::TileLodMode::Distance);
  }
  double lod_scale = options.tile_lod_scale;
  // MAPLIBRE_IVI_TILE_LOD_SCALE overrides it, to compare settings.
  if (const char* v = getenv("MAPLIBRE_IVI_TILE_LOD_SCALE"); v != nullptr && v[0]) {
    char* end = nullptr;
    const double parsed = strtod(v, &end);
    // Only a whole, finite, positive number; anything else is ignored.
    if (end != v && *end == '\0' && std::isfinite(parsed) && parsed > 0) lod_scale = parsed;
  }
  if (lod_scale > 0) m->map->setTileLodScale(lod_scale);
  if (!style_url.empty()) m->map->getStyle().loadURL(style_url);

  {
    std::lock_guard<std::mutex> lock(m->start_mutex);
    m->started = true;
    m->start_ok = true;
    m->start_cv.notify_all();
  }

  loop.run();

  // Tear down on this thread, with our context current.
#ifdef MLIVI_WITH_TERRAIN
  m->settle_timer.reset();
#endif
  m->map.reset();
  m->frontend.reset();
  {
    mln::gfx::BackendScope guard{*m->backend,
                                 mln::gfx::BackendScope::ScopeType::Implicit};
    m->backend->DeleteBuffers();
  }
  m->backend.reset();
  m->loop = nullptr;
  eglMakeCurrent(m->display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
  if (m->surface != EGL_NO_SURFACE) eglDestroySurface(m->display, m->surface);
  eglDestroyContext(m->display, m->context);
}

}  // namespace

// Registers MapLibre's glTF model layer ("type": "gltf") for all maps, once,
// before the first style loads. False if this build can't draw models.
static bool RegisterModelLayer() {
#ifdef MLIVI_WITH_GLTF
  static const bool registered = [] {
    char error[256]{};
    const auto status =
        mln_gltf_layer_register(mln_plugin_register_v1, error, sizeof(error));
    if (status != MLN_PLUGIN_STATUS_OK) {
      std::fprintf(stderr, "maplibre_ivi: no glTF model layer: %s\n", error);
      return false;
    }
    return true;
  }();
  return registered;
#else
  return false;
#endif
}

extern "C" {

MLIVI_EXPORT void mlivi_map_set_tunnels(MlIviMap* m, const double* lat_lon,
                                        const uint32_t* points,
                                        uint32_t tunnels) MLIVI_NOEXCEPT {
#ifdef MLIVI_WITH_TERRAIN
  if (m == nullptr || (tunnels > 0 && (!lat_lon || !points))) return;
  std::vector<MlIviMap::Tunnel> lines;
  for (uint32_t i = 0; i < tunnels; ++i) {
    auto& line = lines.emplace_back().line;
    for (uint32_t k = 0; k < points[i]; ++k, lat_lon += 2) {
      // LatLng throws on anything else.
      if (!std::isfinite(lat_lon[0]) || std::abs(lat_lon[0]) > 90 ||
          !std::isfinite(lat_lon[1])) return;
      line.emplace_back(lat_lon[0], lat_lon[1]);
    }
    if (line.size() < 2) lines.pop_back();
  }
  m->Post([m, lines = std::move(lines)] { m->tunnels = lines; });
#else
  (void)m, (void)lat_lon, (void)points, (void)tunnels;
#endif
}

MLIVI_EXPORT void mlivi_map_set_haze(MlIviMap* m, float red, float green,
                                     float blue, float distance) MLIVI_NOEXCEPT {
#ifdef MLIVI_WITH_TERRAIN
  if (m == nullptr) return;
  m->Post([=] {
    m->haze = mln::Color(red, green, blue, 1.0f);
    m->haze_distance = distance;
  });
#else
  (void)m, (void)red, (void)green, (void)blue, (void)distance;
#endif
}

MLIVI_EXPORT uint32_t mlivi_features(void) MLIVI_NOEXCEPT {
  uint32_t features = 0;
  if (RegisterModelLayer()) features |= MLIVI_FEATURE_MODELS;
#ifdef MLIVI_WITH_SHADOWS
  features |= MLIVI_FEATURE_SHADOWS;
#endif
#ifdef MLIVI_WITH_TERRAIN
  features |= MLIVI_FEATURE_TERRAIN;
#endif
  return features;
}

MLIVI_EXPORT MlIviMap* mlivi_map_create(const MlIviMapOptions* options) MLIVI_NOEXCEPT {
  g_last_error.clear();
  // The first version ended after pitch; later fields are read only when
  // the caller's struct has them, and are zero otherwise.
  constexpr size_t kFirstSize =
      offsetof(MlIviMapOptions, pitch) + sizeof(double);
  if (options == nullptr || options->struct_size < kFirstSize ||
      options->width == 0 || options->height == 0) {
    SetError("invalid options");
    return nullptr;
  }
  MlIviMapOptions copy{};
  std::memcpy(&copy, options,
              std::min(options->struct_size, sizeof(MlIviMapOptions)));
  copy.struct_size = sizeof(MlIviMapOptions);
  options = &copy;
  if (ihs_pv_texture_registrar == nullptr || ihs_pv_egl_context == nullptr) {
    SetError("libihs_shared lacks texture support (needs ABI 1.27 or newer)");
    return nullptr;
  }

  RegisterModelLayer();

  auto m = std::make_unique<MlIviMap>();
  m->pixel_ratio = options->pixel_ratio > 0 ? options->pixel_ratio : 1.0f;
  m->registration = new std::shared_ptr<SharedFrames>(m->frames);
  // Shared with the task: if the wait below times out, the task may still run.
  auto error = std::make_shared<std::string>();
  MlIviMap* raw = m.get();
  const bool ran = RunOnPlatformThread([raw, error] {
    MlIviMap* m = raw;
    m->registrar = ihs_pv_texture_registrar();
    if (m->registrar == nullptr) {
      *error = "no texture registrar (engine not running?)";
      return;
    }
    IhsEglContext egl{};
    egl.struct_size = sizeof(egl);
    if (ihs_pv_egl_context(&egl) != IHS_PV_OK || egl.egl_display == nullptr) {
      *error = "not an EGL backend (a Vulkan backend needs a different path)";
      return;
    }
    m->display = static_cast<EGLDisplay>(egl.egl_display);
    m->config = static_cast<EGLConfig>(egl.egl_config);
    m->share_context = static_cast<EGLContext>(egl.egl_context);

    m->texture_info.type = kFlutterDesktopGpuSurfaceTexture;
    m->texture_info.gpu_surface_config.struct_size =
        sizeof(FlutterDesktopGpuSurfaceTextureConfig);
    m->texture_info.gpu_surface_config.type =
        kFlutterDesktopGpuSurfaceTypeGlTexture2DPerFrame;
    m->texture_info.gpu_surface_config.callback = ObtainDescriptor;
    m->texture_info.gpu_surface_config.user_data = m->registration;
    m->texture_id = FlutterDesktopTextureRegistrarRegisterExternalTexture(
        m->registrar, &m->texture_info);
    if (m->texture_id < 0) *error = "texture registration refused";
    MLIVI_DEBUG("texture registered: id=%lld", static_cast<long long>(m->texture_id));
  });
  if (!ran) {
    // The task may still run later and write into the map: leak it on purpose.
    m.release();
    return nullptr;
  }
  if (!error->empty()) {
    SetError(*error);
    if (raw->texture_id < 0) delete raw->registration;
    return nullptr;
  }

  raw->thread = std::thread(MapThread, raw, *options,
                            options->style_url ? options->style_url : "",
                            options->cache_path ? options->cache_path : "");
  {
    std::unique_lock<std::mutex> lock(raw->start_mutex);
    raw->start_cv.wait(lock, [raw] { return raw->started; });
  }
  if (!raw->start_ok) {
    raw->thread.join();
    const std::string start_error = raw->start_error;
    Unregister(raw->registrar, raw->texture_id, raw->registration);
    SetError(start_error);
    return nullptr;
  }
  return m.release();
}

MLIVI_EXPORT int64_t mlivi_map_texture_id(const MlIviMap* map) MLIVI_NOEXCEPT {
  return map != nullptr ? map->texture_id : -1;
}

MLIVI_EXPORT void mlivi_map_set_size(MlIviMap* m, uint32_t width,
                                     uint32_t height, float pixel_ratio) MLIVI_NOEXCEPT {
  if (m == nullptr || width == 0 || height == 0) return;
  // The pixel ratio is fixed at creation (MapLibre's renderer keeps it), so
  // pixel_ratio is ignored here; recreate the map to change it.
  (void)pixel_ratio;
  m->Post([m, width, height] {
    const float ratio = m->pixel_ratio;
    m->backend->SetPhysicalSize(
        {static_cast<uint32_t>(std::lround(width * ratio)),
         static_cast<uint32_t>(std::lround(height * ratio))});
    m->map->setSize({width, height});
  });
}

MLIVI_EXPORT void mlivi_map_set_style_url(MlIviMap* m, const char* url) MLIVI_NOEXCEPT {
  if (m == nullptr || url == nullptr) return;
  std::string u(url);
  m->Post([m, u] { m->map->getStyle().loadURL(u); });
}

MLIVI_EXPORT void mlivi_map_jump_to(MlIviMap* m, double latitude,
                                    double longitude, double zoom,
                                    double bearing, double pitch) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  m->Post([=] {
    m->MoveTo(mln::CameraOptions()
                  .withCenter(mln::LatLng{latitude, longitude})
                  .withZoom(zoom)
                  .withBearing(bearing)
                  .withPitch(pitch),
              std::nullopt);
  });
}

MLIVI_EXPORT void mlivi_map_ease_to(MlIviMap* m, double latitude,
                                    double longitude, double zoom,
                                    double bearing, double pitch,
                                    uint32_t duration_ms) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  m->Post([=] {
    m->MoveTo(mln::CameraOptions()
                  .withCenter(mln::LatLng{latitude, longitude})
                  .withZoom(zoom)
                  .withBearing(bearing)
                  .withPitch(pitch),
              std::chrono::duration_cast<mln::Duration>(
                  std::chrono::milliseconds(duration_ms)));
  });
}

MLIVI_EXPORT void mlivi_map_look_at(MlIviMap* m, double eye_latitude,
                                    double eye_longitude, double eye_altitude,
                                    double target_latitude,
                                    double target_longitude) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  m->Post([=] {
#ifdef MLIVI_WITH_TERRAIN
    m->look = MlIviMap::Look{{eye_latitude, eye_longitude},
                             eye_altitude,
                             {target_latitude, target_longitude}};
    m->look_at = std::chrono::steady_clock::now();
    m->ease_until = {};
    m->settles = 0;
    if (m->map->getStyle().getTerrain() != nullptr) {
      m->LookAtOnTerrain(*m->look);
      return;
    }
    m->ground.reset();
#endif
    mln::FreeCameraOptions camera;
    camera.setLocation(
        mln::LatLngAltitude{{eye_latitude, eye_longitude}, eye_altitude});
    camera.lookAtPoint(mln::LatLng{target_latitude, target_longitude});
    m->map->setFreeCameraOptions(camera);
  });
}

MLIVI_EXPORT int mlivi_map_set_geojson(MlIviMap* m, const char* source_id,
                                      const char* geojson) MLIVI_NOEXCEPT {
  if (m == nullptr || source_id == nullptr || geojson == nullptr) return 0;
  mln::style::conversion::Error error;
  std::optional<mln::GeoJSON> parsed =
      mln::style::conversion::parseGeoJSON(geojson, error);
  if (!parsed) {
    SetError("set_geojson: " + error.message);
    return 0;
  }
  std::string id(source_id);
  auto data = std::make_shared<mln::GeoJSON>(std::move(*parsed));
  m->Post([m, id, data] {
    m->geojson[id] = std::move(*data);
    m->ApplyGeoJson(id);
  });
  return 1;
}

MLIVI_EXPORT void mlivi_map_track_point(MlIviMap* m, int enabled,
                                        double latitude, double longitude) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  const uint64_t request = ++m->track_requests;
  m->Post([=] {
    m->track_request = request;
    if (enabled != 0) {
      m->tracked = mln::LatLng{latitude, longitude};
    } else {
      m->tracked.reset();
    }
    m->ProjectTracked();
  });
}

MLIVI_EXPORT int mlivi_map_tracked_point(MlIviMap* m, double* out) MLIVI_NOEXCEPT {
  if (m == nullptr || out == nullptr) return 0;
  std::lock_guard<std::mutex> lock(m->tracked_mutex);
  if (m->tracked_for != m->track_requests.load()) return -1;
  for (size_t i = 0; i < m->tracked_screen.size(); i++) {
    out[i] = m->tracked_screen[i];
  }
  return m->tracked_visible ? 1 : 0;
}

MLIVI_EXPORT void mlivi_map_move_by(MlIviMap* m, double dx, double dy) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  m->Post([=] { m->EndLook(); m->map->moveBy({dx, dy}); });
}

MLIVI_EXPORT void mlivi_map_scale_by(MlIviMap* m, double scale, double x,
                                     double y) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  m->Post([=] { m->EndLook(); m->map->scaleBy(scale, mln::ScreenCoordinate{x, y}); });
}

MLIVI_EXPORT void mlivi_map_rotate_by(MlIviMap* m, double x0, double y0,
                                      double x1, double y1) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  m->Post([=] { m->EndLook(); m->map->rotateBy({x0, y0}, {x1, y1}); });
}

MLIVI_EXPORT void mlivi_map_pitch_by(MlIviMap* m, double degrees) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  m->Post([=] { m->EndLook(); m->map->pitchBy(degrees); });
}

MLIVI_EXPORT void mlivi_map_bearing_by(MlIviMap* m, double degrees) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  m->Post([=] {
    m->EndLook();
    const double bearing = m->map->getCameraOptions().bearing.value_or(0);
    m->map->jumpTo(mln::CameraOptions().withBearing(bearing + degrees));
  });
}

MLIVI_EXPORT void mlivi_map_destroy(MlIviMap* m) MLIVI_NOEXCEPT {
  if (m == nullptr) return;
  // 1. No new frames reach the engine.
  Unregister(m->registrar, m->texture_id, m->registration);
  // 2. Stop the map thread; it frees the map and GL objects itself.
  if (m->loop != nullptr) {
    m->loop->invoke([m] { m->loop->stop(); });
  }
  if (m->thread.joinable()) m->thread.join();
  delete m;
}

MLIVI_EXPORT const char* mlivi_last_error(void) MLIVI_NOEXCEPT { return g_last_error.c_str(); }

}  // extern "C"
