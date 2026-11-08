using Dates
using QuartzGetWindow

# Keep recording this many seconds after the program finishes, so that the
# last frames of the window (e.g. the final output of the calculation) are
# included in the movie.
const TRAILING_SECONDS = 1.0

mutable struct ScreenRecorder
    proc::Base.Process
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
# seconds after Julia exits.
function _schedule_stop(proc::Base.Process, delay::Real)
    pid = getpid(proc)
    script = string(
        "sleep ",
        delay,
        "; ps -p ",
        pid,
        " -o comm= | grep -q screencapture && kill -INT ",
        pid,
    )
    Base.run(`sh -c $script`, devnull, devnull, devnull, wait = false)
    return nothing
end

# `screencapture -v` stops and finalises the movie on SIGINT (the same signal
# Ctrl-C sends). Writing to its standard input does nothing.
function _stop(proc::Base.Process)
    Base.process_running(proc) || return nothing
    kill(proc, Base.SIGINT)
    if !_waitfor(proc, 10.0)
        @warn "screencapture did not stop on SIGINT; sending SIGTERM"
        kill(proc, Base.SIGTERM)
        if !_waitfor(proc, 10.0)
            @warn "screencapture did not stop on SIGTERM; sending SIGKILL"
            kill(proc, Base.SIGKILL)
        end
    end
    wait(proc)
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

    inp = Base.PipeEndpoint()
    out = Base.PipeEndpoint()
    err = Base.PipeEndpoint()
    # Run `screencapture` command
    cmd = `screencapture -R$(x),$(y),$(w),$(h) -v $(file)`
    proc = Base.run(cmd, inp, out, err, wait = false)
    recorder = ScreenRecorder(proc, false)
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
    delay > 0 ? _schedule_stop(recorder.proc, delay) : _stop(recorder.proc)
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
