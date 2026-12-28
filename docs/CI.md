# Atlas CI

`build-test.yml` runs for every push and pull request in the Atlas GitHub repository. It uses GitHub's `xcode-27` runner, because the app uses iOS 27 features that Xcode 26 doesn't know. It takes the newest installed Xcode, resolves the Swift packages, builds the app with its tests for the simulator, and runs the unit test target `AtlasTests`.

The app needs a `Secrets.xcconfig`, which Git ignores. The workflow copies `Settings.example.xcconfig` in its place. Those values only reach a server on the same machine, so CI can't touch the live project.

A build error or a failing test fails the run. The image has no Metal toolchain, so a step downloads it. A simulator that doesn't start, or one that never begins the tests in three tries, is skipped with a warning, because the runner has a [known problem](https://github.com/actions/runner-images/issues/15553) with it in public repositories. Look at the step "Run the unit tests" to see whether the tests ran.

There are no certificates, provisioning profiles, TestFlight uploads or App Store Connect secrets here. The interface tests run on the developer's Mac.
