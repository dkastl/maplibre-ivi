# Several screens: centre display and instrument cluster

Cars with AGL often have more than one display: a centre display for
navigation and media, and an instrument cluster behind the steering wheel.
This page describes how ivi-homescreen drives several displays, what that
means for the map plugin, and the plan for a two-screen demo (issue #11).

![Cluster demo, night theme, rendered on the CPU](images/cluster-night.png)

## The cluster demo

`example/lib/cluster.dart` is a cluster layout for a wide panel (1920x720, the
size of many 12.3-inch clusters): two round gauges drawn in Flutter, the map in
the middle. The time and outside temperature are at the top centre, between
the turn arrows; the battery or fuel level is under the left gauge, and the
range and trip under the right one. It is laid out for
1920x720 and scaled to fit other sizes; the map image is scaled with it. The black background lets the
panel's edges disappear into the dashboard on an LCD, which is why many
clusters look round although the panel is a rectangle.

Start it with a Dart argument in the cluster view's `[view.args] dart`:
`--mode=drive`, `--mode=route` or `--mode=shuttle` (the demo mode; see
[demo modes](simulated-drive.md#demo-modes)), or `--cluster` for the
shuttle. The environment variable `MAPLIBRE_IVI_DEMO` does the same for a
single view; it applies to every view of the process, so with several
displays use the argument:

```bash
MAPLIBRE_IVI_DEMO=shuttle WIDTH=1920 HEIGHT=720 tools/run-example.sh
```

The cluster follows the vehicle signals, from a simulated drive or over
KUKSA; see [simulated drive](simulated-drive.md).

## How ivi-homescreen drives several displays

ivi-homescreen offers three ways. They differ in how many Flutter engines run.

| Way | Engines | Fits |
| --- | --- | --- |
| Several outputs of one view (`[[view.output]]` entries 2..N) | One engine, one Flutter view per output (Flutter multi-view) | Centre display and cluster from one app |
| Several `[[view]]` tables | One engine per view | Separate apps per display |
| `wayland-leased-drm` backend | Own process, one connector leased from the running compositor (drm-lease-v1) | A cluster process beside the IVI compositor, AGL's usual split |

- **`[[view.output]]`** pins outputs by connector name (`drm_connector`), or
  by a role name set in udev (`IHS_OUTPUT_NAME`, see ivi-homescreen's
  `docs/config-examples/99-ihs-outputs.rules`), because connector names and
  card numbers differ per board. On `drm-kms-egl` each extra output gets its
  own CRTC and shares the EGL context. On `wayland-egl` each one becomes an
  ivi-shell surface (`surface_id`). Touch can be routed per panel
  (`touch_device`).
- **`wayland-leased-drm`** takes one connector from the compositor and renders
  to it directly, with EGL, Vulkan or CPU. Input comes from evdev. After the
  compositor revokes the lease, the process stops updating until it restarts.

## What it means for the plugin

- **One engine, several views:** the texture registry belongs to the engine,
  so a map texture can be shown in any of its views. Each map is its own
  `MapLibreMap` with its own MapLibre renderer, so a centre map and a
  cluster map run side by side at their own size and camera.
- **One engine per view:** `ihs_pv_texture_registrar()` takes no view
  argument. With several engines in one process it is not yet clear which
  engine's registrar it returns. This needs checking (or an API with a view)
  before maps run in more than one engine.
- **Leased cluster process:** a separate process, so its own engine and
  registrar; nothing special for the plugin.
- Two maps cost two renderers, so roughly twice the rendering work. On a GPU
  that should be fine; on the CPU path (llvmpipe) it is noticeable. Not
  measured yet.

## Plan for a two-screen demo

1. Flutter multi-view in the example: one app, the centre map in view 0 and
   the cluster in view 1, selected by the view id. Configure two outputs with
   `[[view.output]]`.
2. Test in the container with two headless sway outputs (`wayland-egl`,
   two ivi or xdg surfaces), then on hardware with two panels (`drm-kms-egl`).
3. Share one camera state: the cluster map follows the vehicle heading-up at a
   closer zoom, the centre map shows the route. Both come from the same
   vehicle position (#10).
4. Check the registrar question above with several `[[view]]` tables, and
   report upstream if a per-view registrar is needed.
5. Later: the cluster as a leased-DRM process beside the AGL compositor, as
   production clusters are split.

Production clusters show warning lights and speed through a separately
certified path (often a second operating system under a hypervisor). The demo
does not try to do that.
