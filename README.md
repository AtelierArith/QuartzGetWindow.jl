# QuartzGetWindow.jl

[![CI](https://github.com/AtelierArith/QuartzGetWindow.jl/actions/workflows/CI.yml/badge.svg)](https://github.com/AtelierArith/QuartzGetWindow.jl/actions/workflows/CI.yml)

## Description

- This repository [QuartzGetWindow.jl](https://github.com/atelierarith/QuartzGetWindow.jl) gives a julia package for obtaining GUI information for macOS users.
    - For example we can use `getActiveWindowName()` function to get the name of currently active window. The result should be same as [pygetwindow.getActiveWindow](https://github.com/asweigart/PyGetWindow/blob/c5f3070324609e682d082ed53122a36002a3e293/src/pygetwindow/_pygetwindow_macos.py#L14-L22)
    - We also provide `getWindowGeometry(title)` function to get a window position and size with a given `title`. The result should be same as [pygetwindow.getWindowGeometry](https://github.com/asweigart/PyGetWindow/blob/c5f3070324609e682d082ed53122a36002a3e293/src/pygetwindow/_pygetwindow_macos.py#L44-L50)
    - `getActiveWindowGeometry()` combines the two functions above and returns `nothing` when there is no active window.

- Note that our pacakge [QuartzGetWindow.jl](https://github.com/atelierarith/QuartzGetWindow.jl) uses [CoreGraphics](https://developer.apple.com/documentation/coregraphics) library on macOS. This approach is similar to [QuartzImageIO.jl](https://github.com/JuliaIO/QuartzImageIO.jl).

## Requirements

- macOS. The package is implemented with `ccall`s into the system
  CoreGraphics/CoreFoundation frameworks, so it does not work on other platforms.
- **Screen Recording** permission (System Settings → Privacy & Security → Screen
  Recording) for the process that loads this package. macOS only reports window
  *titles* to processes with that permission; without it you get the application
  names but empty titles.

## API

| Function | Returns |
| --- | --- |
| `getAllActiveWindowNames()` | `Vector{String}` of `"<owner> <title>"` for every on-screen window, frontmost first |
| `getActiveWindowName()` | Name of the frontmost normal window, or `nothing` |
| `getWindowGeometry(title)` | `(x, y, width, height)` of a window as `NTuple{4, Cint}`, or `nothing` |
| `getActiveWindowGeometry()` | Geometry of the frontmost normal window, or `nothing` |
| `getScreensize()` | `(width, height)` of the main display in **pixels** |

## Application

You can record an active window during the calculation.

```julia
using Dates
using QuartzGetWindow

# Keep recording this many seconds after the program finishes, so that the
# last frames of the window (e.g. the final output of the calculation) are
# included in the movie.
const TRAILING_SECONDS = 1.0

mutable struct ScreenRecorder
    proc::Base.Process   # `screencapture`
    holder::Base.Process # keeps the standard input of `screencapture` open
    stopped::Bool
end

# Wait until `proc` exits, or until `timeout` seconds have passed.
function _waitfor(proc::Base.Process, timeout::Real)
    t0 = time()
    while Base.process_running(proc)
        time() - t0 > timeout && return false
        sleep(0.05)
    end
    return true
end

# Stop `screencapture` after `delay` seconds. The helper is a detached process,
# so it survives this Julia process: the recording keeps running for `delay`
# seconds after Julia exits. Once `screencapture` has finished writing the
# movie, the helper also terminates `holder`.
function _schedule_stop(recorder::ScreenRecorder, delay::Real)
    pid = getpid(recorder.proc)
    hpid = getpid(recorder.holder)
    script = """
    sleep $(delay)
    if ps -p $(pid) -o comm= | grep -q screencapture; then
        kill -INT $(pid)
        while kill -0 $(pid) 2>/dev/null; do sleep 0.1; done
    fi
    ps -p $(hpid) -o comm= | grep -q sleep && kill $(hpid)
    """
    Base.run(detach(`sh -c $script`), devnull, devnull, devnull, wait = false)
    return nothing
end

# `screencapture -v` stops and finalises the movie on SIGINT (the same signal
# Ctrl-C sends).
function _stop(recorder::ScreenRecorder)
    proc = recorder.proc
    if Base.process_running(proc)
        kill(proc, Base.SIGINT)
        if !_waitfor(proc, 10.0)
            @warn "screencapture did not stop on SIGINT; sending SIGTERM"
            kill(proc, Base.SIGTERM)
            if !_waitfor(proc, 10.0)
                @warn "screencapture did not stop on SIGTERM; sending SIGKILL"
                kill(proc, Base.SIGKILL)
            end
        end
    end
    wait(proc)
    Base.process_running(recorder.holder) && kill(recorder.holder)
    return nothing
end

function start(::Type{ScreenRecorder})
    geometry = getActiveWindowGeometry()
    if geometry === nothing
        @warn "No active window found. Nothing will be recorded."
        return nothing
    end
    x, y, w, h = geometry
    file = "$(Dates.now()).mov"

    # `screencapture -v` also stops as soon as its standard input reaches EOF.
    # If stdin were a pipe owned by Julia, the recording would end the moment
    # Julia exits. Instead, feed it from a detached `sleep` that keeps the pipe
    # open until we stop the recording ourselves.
    holder = `sleep 86400`
    cmd = `screencapture -R$(x),$(y),$(w),$(h) -v $(file)`
    chain = Base.run(pipeline(detach(holder), detach(cmd)), wait = false)
    holder_proc, proc = chain.processes
    recorder = ScreenRecorder(proc, holder_proc, false)
    # `screencapture` is a separate process: it keeps recording after Julia
    # exits unless it is told to stop. Make sure it is cleaned up even when
    # `quit` is never called.
    atexit(() -> quit(recorder; delay = TRAILING_SECONDS))
    return recorder
end

# Stop recording. Returns immediately; with `delay > 0` the stop is performed
# by a detached helper, so the movie keeps growing after Julia exits.
function quit(recorder::ScreenRecorder; delay::Real = 0)
    recorder.stopped && return nothing
    recorder.stopped = true
    delay > 0 ? _schedule_stop(recorder, delay) : _stop(recorder)
    return nothing
end

function main()
    @info "Start recording..."
    sleep(1.0)
    recorder = start(ScreenRecorder)
    recorder === nothing && return nothing
    try
        # Do something
        sleep(1.0)
        println("Count down")
        for i = 5:-1:1
            println("i=$(i)")
            sleep(0.5)
        end
        println("🚀")
    finally
        # Stop `screencapture` process even if the code above throws.
        # Recording continues for TRAILING_SECONDS after this program finishes.
        quit(recorder; delay = TRAILING_SECONDS)
        @info "Quit"
    end
    return nothing
end

main()
```

The recording keeps running for `TRAILING_SECONDS` (default `1.0`) after the
Julia process exits, so the last frames of the window are included in the movie.

You will get the following result:

https://github.com/user-attachments/assets/d65a982e-ca71-4e1d-bf1a-da9a8a55a90b


## Limitations

- "Active window" means the frontmost window of layer 0 (`kCGWindowLayer == 0`)
  that reports a title and covers a non-empty area. macOS offers no public API
  that says which window currently has the keyboard focus, so this is a
  heuristic: palettes, popovers and helper windows can occasionally be picked up.
  When no window reports a title (e.g. the Screen Recording permission is
  missing) the frontmost layer-0 window is returned instead.
- `getWindowGeometry(title)` identifies windows by their name. If several windows
  share the same name the frontmost match is returned.
- Window titles may be empty on Apple M-series machines, in which case only the
  application name is returned. Granting the Screen Recording permission fixes
  most of these cases.
- `screencapture -v` is a separate process. The example stops it with `SIGINT`
  (which finalises the movie) and registers an `atexit` hook, so it also stops
  when Julia exits. Because `screencapture` also stops when its stdin reaches
  EOF, stdin is fed from a detached `sleep` process instead of a Julia pipe.
  The trailing second is handled by a detached `sh` helper, which means the
  Julia process itself exits immediately. If Julia is killed
  with `SIGKILL` nothing can clean it up; stop it manually with
  `pkill screencapture`.
