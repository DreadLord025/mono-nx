# Launcher architecture (`native/shared`)

The interpreter NRO (`native/interpreter`) and the AOT host (`native/aot`) share the launcher sources in
`native/shared/`. Both are statically linked against Mono (and ICU, libnx, and whatever native libraries the DL
shims cover).

## Files

| File | Role |
| --- | --- |
| `core.c`, `core.h` | `application_initialize`, `application_configure_mono`, `application_terminate`, `mono_nx_exit`, fatal error handling, console/pad helpers, INI parsing. |
| `heap.c` | Overrides `__libnx_initheap` to split the Horizon heap between newlib/libnx and Mono's fake-mmap arena. |
| `io_util.c`, `io_util.h` | stdio redirection (svc debug output, UDP, file), ICU data loading, `io_debugf`, `io_strdup`. |
| `log_path.c`, `log_path.h` | `strftime` expansion and collision suffix for `file_io_redirect` (fork addition). |
| `io_shims.c` | `pread`/`pwrite` shims for newlib. |
| `dl_shim*.c`, `dl_shim*.h` | Static replacement for `dlopen`/`dlsym`: per-library symbol tables (libnx, SDL2, OpenGL, OpenAL, .NET native, cimgui, ...). |
| `third_party/ini/` | benhoyt/inih INI parser (BSD-3-Clause). |
| `third_party/cimgui/` | Dear ImGui + cimgui sources used by the DL shim and `explorer_demo`. |

## Boot sequence

1. **Heap init** (`__libnx_initheap`, `heap.c`) runs before libnx/newlib are usable.
   - Heap address/size come from the hbmenu heap override or `svcSetHeapSize` (same logic as libnx).
   - `newlib_size = (size <= 2 GiB) ? size * 2 / 3 : size / 2`.
   - `mono_heap_start` is `addr + newlib_size` rounded up to 4 MiB; newlib's `fake_heap_start/end` cover
     `[addr, mono_heap_start)`; `mono_nx_fakemmap_init(mono_heap_start, mono_heap_end)` gives the rest to Mono's
     fake-mmap allocator (Mono uses it as its address space, so `malloc` inside Mono still comes from newlib).
   - `heap_debug()` prints both ranges once logging is available.
2. **`application_initialize(configFile)`** (`core.c`):
   - `ini_parse` fills `struct AppConfiguration g_config` (`handle_ini_line`). Unknown keys are errors; parsing
     continues on error (inih default), `ini_parse` returns the failing line.
   - Detects applet mode via `appletGetAppletType()`; in applet mode the error applet is skipped in favour of the
     console fallback.
   - `force_full_application` aborts in applet mode with an explanatory message.
   - `runtime_logging` implies `logging`; `force_console_init` initialises the libnx console.
   - `csrngInitialize()` (best effort).
   - stdio redirection, at most one active: `file_io_redirect` (path resolved through `log_path_resolve`, opened in
     append mode, unbuffered), else `udp_io_redirect` (UDP port 9999), else `svc_io_redirect`.
   - Requires `icu`, `assembly_dir`, `config_dir`; loads the ICU data file with `io_init_libicu`; if
     `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT` is set, a failed ICU check is tolerated (invariant mode).
   - `mono_set_dirs(assembly_dir, config_dir)`.
   - `enable_debug_server = true` starts the Mono soft debugger on `0.0.0.0:55555`
     (`--debugger-agent=transport=dt_socket,server=y,address=0.0.0.0:55555`), which needs sockets; connect with the
     Mono debugger in VS Code or `sdb`.
3. **`application_configure_mono()`**: installs `on_mono_log` (when `runtime_logging` is on, logs all domains at
   debug level; fatal Mono log messages go through `fatal_error`), registers the DL shim (`dlshim_loadLibrary` ...)
   unless built with `DLSHIM_DISABLE`, and installs `Mono_unhandledExceptionHook` (prints the exception and calls
   `fatal_error`).
4. **Program**: interpreter or AOT host runs its managed code (`mono_jit_exec`), then calls
   `application_terminate()` (forces `mono_nx_jit_force_dispose`, releases the fake mmap, stops sockets, console and
   ICU, frees config strings). With `exit_process_on_end = true` it calls `application_force_exit()`
   (`__nx_applet_exit_mode = 1; exit(0)`), because Mono cannot be re-initialised in the same process.

## Fatal errors

`fatal_error(message)`:

- Title-takeover mode: tries the system error applet (`errorApplicationCreate/Show`, title "Fatal error occurred in
  mono-nx, open details for more information."); on success exits the process.
- Applet mode or failure: initialises the libnx console/text console, prints the message, waits for `+` or `-`
  (polling `padUpdate` and `consoleUpdate`), then exits. If a graphics API already owns the display this can leave
  a blank screen, so the applet path is best effort.

## stdio redirection

`redirect_newlib_io` replaces the `STD_OUT`/`STD_ERR` devoptab entries with the selected backend and switches
`stdout`/`stderr` to line buffering. `printf`/`puts` from native code and from Mono both go through it.

| Option | Backend |
| --- | --- |
| `svc_io_redirect = true` | `svcOutputDebugString` (emulator logs). |
| `udp_io_redirect = <ip>` | UDP datagrams to `<ip>:9999`, 256-byte chunks; listen with `nc -ulp 9999`. |
| `file_io_redirect = <path or template>` | Append to file. `%`-tokens are expanded once at start-up with local time (`strftime`, numeric specifiers); if the file exists a `-2`, `-3`, ... suffix is inserted before the extension (up to 1000). The stream is unbuffered so the tail survives `svcExitProcess`/`abort`/`g_error`. |

When no redirection is active, `console_ensure_init()` initialises the libnx console; SDL2/OpenGL apps should not
let that happen or should call `console_dispose()` (see `force_console_init = false`).

## `config.ini` reference

`[mono]`

| Key | Type | Meaning |
| --- | --- | --- |
| `logging` | bool | mono-nx launcher messages (`io_debugf`). |
| `runtime_logging` | bool | Mono runtime log messages (implies `logging`). |
| `icu` | path | ICU data file (`icudt77l.dat`). |
| `assembly_dir` | path list (`;`) | Where Mono finds BCL/framework DLLs. |
| `config_dir` | path | Mono config directory. |
| `default_assembly` | path | Assembly launched when no `argv[1]` is given. |
| `enable_debug_server` | bool | Start the soft debugger on port 55555 (`true` only). |

`[nx]`

| Key | Type | Meaning |
| --- | --- | --- |
| `svc_io_redirect` | bool | Redirect stdio to `svcOutputDebugString`. |
| `udp_io_redirect` | ip | Redirect stdio to UDP port 9999. |
| `file_io_redirect` | path/template | Redirect stdio to a file (`strftime` tokens allowed). |
| `force_console_init` | bool | Initialise the console even if the program may use graphics. |
| `exit_process_on_end` | bool | Exit the process (and hbmenu) when the program ends. |
| `force_full_application` | bool | Refuse to start in applet mode. |

Bool keys accept the literal `true` (anything else is `false`). Unquoted values are trimmed by inih; surrounding
single or double quotes are stripped for string paths. Only one of `svc_io_redirect`, `udp_io_redirect`,
`file_io_redirect` is honoured (`file`, then `udp`, then `svc`).

## DL shims

Horizon homebrew cannot `dlopen`; all native libraries are linked statically at NRO build time. `dl_shim.c` builds a
table of `{name, function}` entries per library; `dlshim_loadLibrary` matches a library name and `dlshim_getSymbol`
looks the symbol up. `DLSHIM_SDL2`, `DLSHIM_SDL2_IMAGE`, `DLSHIM_CIMGUI`, `DLSHIM_OPENGL`, `DLSHIM_OPENAL` and the
`.NET` table are selected by Makefile flags (`MONO_NX_USE_*` in the interpreter Makefile). AOT builds compile the
launcher with `DLSHIM_DISABLE=1` and rely on `direct-pinvoke` instead.
