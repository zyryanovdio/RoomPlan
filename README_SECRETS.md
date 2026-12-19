# Local build settings

RoomPlan runs in the simulator without signing credentials, a backend, or an API key.

## Device signing

Copy `Configuration/Development.xcconfig.example` to `Configuration/Development.xcconfig`. Set `DEVELOPMENT_TEAM` and `PRODUCT_BUNDLE_IDENTIFIER` there. Both app configurations read these overrides through `Configuration/SampleCode.xcconfig`. An optional `Configuration/DevelopmentLocal.xcconfig` takes precedence.

The default identifier is preserved for existing installations. Changing it creates a separate app sandbox. To use iCloud Drive, configure the iCloud Documents capability for your signing team and the matching `iCloud.<bundle identifier>` container. Verify that the provisioning profile includes those entitlements.

## Optional environment values

The current app has no calls to the optional `Secrets.swift` helper. The helper checks process environment variables first and attempts to read a local `.env` file as a fallback. Xcode does not copy a repository-level `.env` into this app. Build signing uses the xcconfig files above.

Use the helper only for non-sensitive development settings. Keep credentials out of source, app resources, shared schemes, logs, and exported room folders. Never embed a server credential in a client application.
