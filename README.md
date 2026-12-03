# Appcircle _Wait for Android emulator_ component

Wait for Android emulator to boot

## Required Inputs

- `AC_TEST_DEVICE`: Test Device. Specifies device for the test. If you use an emulator other than Pixel_3a, you need to create it by yourself.
- `AC_TEST_ADB_ARGUMENTS`: ADB arguments for the device. You may add new arguments but don't change the default ones such as no-window.

## Optional Inputs

- `AC_TEST_ADB_WAIT_SECONDS`: Boot Timeout. Specifies the number of seconds the component must wait for the emulator to boot.
- `AC_SIGNED_APK_PATH`: Signed APK Path. Optional full path of the **signed** APK file to install after the emulator boots.

## Running tests

Unit tests use RSpec and the Ruby standard library only (no Gemfile or Bundler).

```bash
gem install rspec
ruby test/test_main.rb
```

The run prints one line per test and a line coverage report for `main.rb` at the end. Tests never run the Android SDK, `adb` or the emulator, never use the network, and only write inside a temporary directory.
