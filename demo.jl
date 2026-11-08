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
    return recorder
end

function quit(recorder::ScreenRecorder)
    # press q key
    write(recorder.procref[], "q")
    return nothing
end

function main()
    @info "Start recording..."
    sleep(1.0)
    recorder = start(ScreenRecorder)
    recorder === nothing && return nothing
    # Do something
    sleep(1.0)
    println("Count down")
    for i = 5:-1:1
        println("i=$(i)")
        sleep(0.5)
    end
    println("🚀")
    # Stop `screencapture` process
    quit(recorder)
    @info "Quit"
    return nothing
end

main()
