# Atlas CI

`build-test.yml` runs for every push and pull request in the Atlas GitHub
repository. It uses GitHub's macOS 26 runner, selects the newest installed Xcode,
resolves Swift packages, builds the app without signing, and runs the Atlas unit
test target on the first available iPhone simulator.

The workflow intentionally excludes distribution, TestFlight, certificates,
provisioning profiles, and App Store Connect secrets. UI tests are not part of
this first CI gate; `AtlasTests` provides the deterministic unit and integration
coverage established in T5/T6.

If a future SDK bump requires a newer Xcode than the runner provides, check the
official `actions/runner-images` macOS 26 software manifest before changing the
runner label. The workflow selects the newest installed Xcode automatically.
