# KUKSA.val v2 protocol

`kuksa/val/v2/*.proto` are copied unchanged from
[eclipse-kuksa/kuksa-proto](https://github.com/eclipse-kuksa/kuksa-proto) at
commit `28bf76ae57085dad425eedd95bc7bd442e1314a7`, the revision that
KUKSA Databroker 0.7.2 uses. Apache License 2.0, copyright Contributors to the
Eclipse Foundation.

The Dart code in `lib/src/generated/` is generated from them:

```bash
protoc -I proto -I /usr/include \
  --dart_out=grpc:lib/src/generated \
  proto/kuksa/val/v2/val.proto proto/kuksa/val/v2/types.proto
```

with `protoc_plugin` 25.1 (for `protobuf` 6, which brings the well-known types
such as `Timestamp`).
