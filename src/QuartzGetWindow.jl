"""
    QuartzGetWindow

Obtain information about on-screen windows on macOS using
[CoreGraphics](https://developer.apple.com/documentation/coregraphics)
(specifically `CGWindowListCopyWindowInfo`).

Apple restricts window titles to processes that have been granted the
**Screen Recording** permission (System Settings → Privacy & Security →
Screen Recording). Without that permission macOS reports window owners but
hides the window names, so the returned strings contain only the application
name.
"""
module QuartzGetWindow

using Libdl
using ObjectiveC.CoreFoundation: CFDictionaryRef, CFString, CFStringRef

# Types
const CFArrayRef = Ptr{Cvoid}

# Libs
const CoreGraphics =
    Libdl.find_library(["/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"])

# ---

# Taken from CG_const.jl in QuartzImageIO.jl
const kCGNullWindowID = 0
const kCGWindowListExcludeDesktopElements = 16
const kCGWindowListOptionOnScreenOnly = 1
const kCGWindowLayerNormal = 0

# Taken from QuartzImageIO.jl
const kCFNumberSInt32Type = Cint(3)

export getActiveWindowName
export getWindowGeometry
export getActiveWindowGeometry
export getScreensize
export getAllActiveWindowNames

# ---
# CoreFoundation helpers
#
# The functions below do not retain the values they return: a value obtained
# with `CFDictionaryGetValue` is owned by the dictionary, so it must not be
# released. Objects we create ourselves (`CFString`) and the window list
# returned by `CGWindowListCopyWindowInfo` are owned by us and are released
# with `CFRelease`.

function CFRelease(ref::Ptr{T}) where {T}
    ref == C_NULL && return nothing
    ccall(:CFRelease, Cvoid, (Ptr{Cvoid},), ref)
    return nothing
end

function CFArrayGetCount(arr::CFArrayRef)
    arr == C_NULL && return 0
    return ccall(:CFArrayGetCount, Clong, (CFArrayRef,), arr)
end

function CFArrayGetValueAtIndex(arr::CFArrayRef, i::Integer)
    return ccall(:CFArrayGetValueAtIndex, Ptr{Cvoid}, (CFArrayRef, Clong), arr, i)
end

# The keys of the dictionaries returned by `CGWindowListCopyWindowInfo` are
# `CFString`s (`CGWindow.h`). They are looked up with `CFString`s that we create
# ourselves, which is release/retain-safe and works on every supported Julia.
_cfget(dict::CFDictionaryRef, key::CFStringRef) = _cfget(Ptr{Cvoid}(dict), key)

function _cfget(dict::Ptr{Cvoid}, key::CFStringRef)
    dict == C_NULL && return C_NULL
    return ccall(:CFDictionaryGetValue, Ptr{Cvoid}, (Ptr{Cvoid}, CFStringRef), dict, key)
end

# Look up a key given as a Julia string. The intermediate `CFString` is created
# by us, so it is released after use.
function _cfget(dict::Ptr{Cvoid}, key::AbstractString)
    keyref = Base.unsafe_convert(CFStringRef, CFString(key))
    try
        return _cfget(dict, keyref)
    finally
        CFRelease(keyref)
    end
end

_cfget(dict::CFDictionaryRef, key::AbstractString) = _cfget(Ptr{Cvoid}(dict), key)

function _cfnumber(ref::Ptr{Cvoid}, numtype::Cint = kCFNumberSInt32Type)
    ref == C_NULL && return nothing
    out = Ref{Cint}(0)
    ok = ccall(:CFNumberGetValue, Bool, (Ptr{Cvoid}, Cint, Ptr{Cint}), ref, numtype, out)
    return ok ? out[] : nothing
end

function _cfstring(dict::CFDictionaryRef, key::AbstractString)
    ref = _cfget(dict, key)
    ref == C_NULL && return ""
    return String(CFString(convert(CFStringRef, ref)))
end

# `kCGWindowBounds` is a dictionary with the keys "X", "Y", "Width" and
# "Height". Values are stored as `CGFloat`s and are truncated here, which is
# what `pygetwindow.getWindowGeometry` returns as well.
function _cfbounds(dict::CFDictionaryRef, key::AbstractString)
    ref = _cfget(dict, key)
    ref == C_NULL && return nothing
    bounds = Ptr{Cvoid}(ref)
    x = _cfnumber(_cfget(bounds, "X"))
    y = _cfnumber(_cfget(bounds, "Y"))
    w = _cfnumber(_cfget(bounds, "Width"))
    h = _cfnumber(_cfget(bounds, "Height"))
    (x === nothing || y === nothing || w === nothing || h === nothing) && return nothing
    return (x, y, w, h)
end

# ---

# A single entry of `CGWindowListCopyWindowInfo`. `layer` and `bounds` can be
# missing in the dictionary, so they are allowed to be `nothing`.
struct _Window
    owner::String
    name::String
    bounds::Union{NTuple{4, Cint}, Nothing}
    layer::Union{Cint, Nothing}
end

# The string used as the public identifier of a window, e.g. the value returned
# by `getActiveWindowName` and accepted by `getWindowGeometry`.
function _title(w::_Window)
    isempty(w.name) && return w.owner
    isempty(w.owner) && return w.name
    return "$(w.owner) $(w.name)"
end

# A window is a candidate for the "active" window only if it is a normal
# window and it actually covers some area on the screen.
function _isnormal(w::_Window)
    w.layer === nothing && return false
    w.layer == kCGWindowLayerNormal || return false
    w.bounds === nothing && return false
    w.bounds[3] > 0 || return false
    w.bounds[4] > 0 || return false
    return !isempty(_title(w))
end

"""
    _windows() -> Vector{_Window}

Enumerate all on-screen windows, frontmost first. The returned `CFArray` is
released before returning, and window dictionaries whose values are missing
(which happens for windows the process is not allowed to inspect) are handled
without error.
"""
function _windows()
    windows = @ccall CoreGraphics.CGWindowListCopyWindowInfo(
        (kCGWindowListExcludeDesktopElements | kCGWindowListOptionOnScreenOnly)::Cint,
        kCGNullWindowID::Cint,
    )::CFArrayRef
    windows == C_NULL && return _Window[]

    out = _Window[]
    try
        nwindows = CFArrayGetCount(windows)
        for i in 0:(nwindows - 1)
            win = CFArrayGetValueAtIndex(windows, i)
            win == C_NULL && continue
            dict = convert(CFDictionaryRef, win)
            push!(
                out,
                _Window(
                    _cfstring(dict, "kCGWindowOwnerName"),
                    _cfstring(dict, "kCGWindowName"),
                    _cfbounds(dict, "kCGWindowBounds"),
                    _cfnumber(_cfget(dict, "kCGWindowLayer")),
                ),
            )
        end
    finally
        CFRelease(windows)
    end
    return out
end

function _activewindow()
    # Some windows reported by the window server have no title (menus, popups,
    # helper windows, or every window when the Screen Recording permission is
    # missing). Prefer the frontmost normal window that reports a title and
    # fall back to the frontmost normal window otherwise.
    fallback = nothing
    for w in _windows()
        _isnormal(w) || continue
        isempty(w.name) || return w
        fallback === nothing && (fallback = w)
    end
    return fallback
end

# ---

"""
    getAllActiveWindowNames() -> Vector{String}

Return the names of all on-screen windows, in front-to-back order.

Each name has the form `"<owner> <window title>"`, e.g. `"Safari Julia"`.
Windows without a title are reported by their owner name only.

Window titles are only visible to processes with the Screen Recording
permission; without it most entries contain only the owner name.
"""
function getAllActiveWindowNames()
    names = String[]
    for w in _windows()
        title = _title(w)
        isempty(title) || push!(names, title)
    end
    return names
end

"""
    getActiveWindowName() -> Union{String, Nothing}

Return the name of the frontmost normal window (`kCGWindowLayer == 0`) that
covers a non-empty area, or `nothing` if no such window exists.

Windows without a title are only used as a fallback (e.g. when the Screen
Recording permission is missing), so the returned name normally includes the
window title. The value can be passed to [`getWindowGeometry`](@ref).

See also [`getActiveWindowGeometry`](@ref).
"""
function getActiveWindowName()::Union{String, Nothing}
    w = _activewindow()
    return w === nothing ? nothing : _title(w)
end

"""
    getWindowGeometry(title) -> Union{NTuple{4, Cint}, Nothing}

Return the position and the size of the window whose name is `title` as
`(x, y, width, height)`, or `nothing` if no window matches.

`title` must be a value returned by [`getAllActiveWindowNames`](@ref) or
[`getActiveWindowName`](@ref). If several windows share the same title the
frontmost one is returned. Coordinates are in pixels relative to the top-left
corner of the main display and can be negative for windows placed on another
display.
"""
function getWindowGeometry(title::AbstractString)::Union{NTuple{4, Cint}, Nothing}
    for w in _windows()
        _title(w) == title || continue
        return w.bounds
    end
    return nothing
end

"""
    getActiveWindowGeometry() -> Union{NTuple{4, Cint}, Nothing}

Return the geometry of the frontmost window, or `nothing` if
[`getActiveWindowName`](@ref) returns `nothing`.
"""
function getActiveWindowGeometry()::Union{NTuple{4, Cint}, Nothing}
    w = _activewindow()
    return w === nothing ? nothing : w.bounds
end

"""
    getScreensize() -> Tuple{Cint, Cint}

Return the width and the height of the main display as `(width, height)`.

The values are measured in **pixels**, so on a Retina display they are twice
the point-based size reported by e.g. `pygetwindow.getScreensize`.
"""
function getScreensize()
    displayid = @ccall CoreGraphics.CGMainDisplayID()::Cuint
    w = @ccall CoreGraphics.CGDisplayPixelsWide(displayid::Cuint)::Cint
    h = @ccall CoreGraphics.CGDisplayPixelsHigh(displayid::Cuint)::Cint
    return (w, h)
end

end # module QuartzGetWindow
