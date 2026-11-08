using Dates
using QuartzGetWindow

struct ScreenRecorder
    procref::Ref{Base.Process}
end

function ScreenRecorder(proc::Base.Process)
    ScreenRecorder(Ref(proc))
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
    recorder = ScreenRecorder(proc)
    # `screencapture` is a separate process: it keeps recording after Julia
    # exits unless it is told to stop. Make sure it is cleaned up even when
    # `quit` is never called.
    atexit(() -> quit(recorder))
    return recorder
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

function quit(recorder::ScreenRecorder)
    proc = recorder.procref[]
    if Base.process_running(proc)
        # `screencapture -v` stops and finalises the movie on SIGINT (the same
        # signal Ctrl-C sends). Writing to its standard input does nothing.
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
        # Stop `screencapture` process even if the code above throws
        quit(recorder)
        @info "Quit"
    end
    return nothing
end

main()
