# Running the dotnet test suite

Tests run inside the NRO through a custom xunit runner (`managed/test_runner`, based on the Android standalone
runner).

Build a test project for libnx, for example the common tests:

```sh
./build.sh -c "$CONFIGURATION" --cross -a arm64 --os libnx \
  --projects $MONO_NX_ROOT/src/libraries/Common/tests/Common.Tests.csproj
```

Then copy the test assembly to the SD card and run it with the `test_runner` project (`managed/test_runner`) on
the console. Some dotnet runtime tests pass; failures that come from missing OS APIs (see the "does not work"
list in the README) are expected.
