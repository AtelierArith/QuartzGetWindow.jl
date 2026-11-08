using Test
using QuartzGetWindow
using Aqua
using JET

@testset "Aqua" begin
    Aqua.test_all(QuartzGetWindow)
end

@testset "JET" begin
    JET.report_package(QuartzGetWindow)
end

@testset "getScreensize" begin
    w, h = getScreensize()
    @test w > 0
    @test h > 0
end

@testset "getAllActiveWindowNames" begin
    names = getAllActiveWindowNames()
    @test names isa Vector{String}
    @test all(!isempty, names)
    @test all(n -> n == strip(n), names)
end

@testset "getWindowGeometry" begin
    @test isnothing(getWindowGeometry("__no_such_window__"))

    for name in getAllActiveWindowNames()
        r = getWindowGeometry(name)
        r === nothing && continue
        @test r isa NTuple{4, Cint}
        _, _, w, h = r
        # Windows can be partially off-screen, but never have a negative size.
        @test w ≥ 0
        @test h ≥ 0
    end
end

@testset "missing window attributes" begin
    # macOS hides the attributes of windows the process is not allowed to
    # inspect: the corresponding dictionary values are NULL. Reading them must
    # not crash (this used to segfault).
    dict = convert(QuartzGetWindow.CFDictionaryRef, Ptr{Cvoid}(C_NULL))
    @test QuartzGetWindow._cfstring(dict, "kCGWindowName") == ""
    @test isnothing(QuartzGetWindow._cfbounds(dict, "kCGWindowBounds"))
    layer = QuartzGetWindow._cfget(dict, "kCGWindowLayer")
    @test isnothing(QuartzGetWindow._cfnumber(layer))
end

@testset "active window" begin
    name = getActiveWindowName()
    @test name === nothing || name isa String
    if name !== nothing
        @test !isempty(name)
        geometry = getActiveWindowGeometry()
        @test geometry isa NTuple{4, Cint}
        @test getWindowGeometry(name) == geometry
    else
        @test isnothing(getActiveWindowGeometry())
    end
end
