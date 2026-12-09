#import "Basic";
#import "Windows";
#import "Windows_Utf8";
#import "Flat_Pool";

BUILD_FLAGS :: "+Iprof";

WNDPROC :: #type (hWnd: HWND, Msg: u32, wParam: WPARAM, lParam: LPARAM) -> s64 #foreign;
WNDCLASS :: struct {
    style: u32;
    lpfnWndProc: WNDPROC;
    cbClsExtra: s32;
    cbWndExtra: s32;
    hInstance: HANDLE;
    hIcon: HICON;
    hCursor: HCURSOR;
    hbrBackground: HBRUSH;
    lpszMenuName: *u16;
    lpszClassName: *u16;
};

kernel32 :: #library,system "kernel32";
user32 :: #library,system "user32";
gdi32 :: #library,system "gdi32";
GetModuleHandleExA :: (
    dwFlags: DWORD,
    lpModuleName: *u16,
    phModule: *HMODULE
) -> BOOL #foreign kernel32;
RegisterClassW :: (lpWndClass: WNDCLASS) -> s16 #foreign user32;
GetMessageW :: (
    lpMsg: *MSG,
    hWnd: HWND,
    wMsgFilterMin: u32,
    wMsgFilterMax: u32
) -> BOOL #foreign user32;

PAINTSTRUCT :: struct {
    hdc: HDC;
    fErase: BOOL;
    rcPaint: RECT;
    fRestore: BOOL;
    fIncUpdate: BOOL;
    rgbReserved: [32]u8;
};
BeginPaint :: (hWnd: HWND, lpPaint: *PAINTSTRUCT) -> HDC #foreign user32;
EndPaint :: (hWnd: HWND, lpPaint: *PAINTSTRUCT) -> BOOL #foreign user32;
PatBlt :: (hdc: HDC, x: s32, y: s32, w: s32, h: s32, rop: DWORD) -> BOOL #foreign gdi32;
CreateDIBSection :: (
    hdc: HDC,
    pbmi: *BITMAPINFO,
    usage: u32,
    ppvBits: **void,
    hSection: HANDLE,
    offset: DWORD
) -> HBITMAP #foreign gdi32;
StretchDIBits :: (
    hdc: HDC,
    xDest: s32,
    yDest: s32,
    DestWidth: s32,
    DestHeight: s32,
    xSrc: s32,
    ySrc: s32,
    SrcWidth: s32,
    SrcHeight: s32,
    lpBits: *void,
    lpbmi: *BITMAPINFO,
    iUsage: u32,
    rop: DWORD
) -> s32 #foreign gdi32;
SRCCOPY :: 0x00CC0020;

// TO-DO: These will not be global later.
Running: bool;

BitmapInfo: BITMAPINFO;
BitmapMemory: *void;
BitmapWidth: s32;
BitmapHeight: s32;
BytesPerPixel :: 4;
MaxBitmapWidth :: 2560;
MaxBitmapHeight :: 1440;
MaxBitmapBytes :: MaxBitmapWidth * MaxBitmapHeight * BytesPerPixel;

Memory_Strategy :: enum { REALLOC; HEAP_CHUNK; STATIC; STACK; }
MemoryStrategy :: Memory_Strategy.HEAP_CHUNK;

#if MemoryStrategy == .STATIC StaticBitmapMemory: [MaxBitmapBytes]u8 = ---;
#if MemoryStrategy == .STACK #run {
    #import "Compiler";
    set_build_options_dc(.{append_linker_arguments = .["/STACK:33554432"]});
}

CallbackContext: *#Context;

RenderWeirdGradient :: (XOffset: u32, YOffset: u32) {
    Pitch: s64 = BitmapWidth * BytesPerPixel;
    Row := cast(*u8) BitmapMemory;
    for Y: 0..cast(u32)BitmapHeight - 1 {
        Pixel := cast(*u32) Row;
        for X: 0..cast(u32)BitmapWidth - 1 {
            // The pixel is as RR GG BB 00, but, given this is a little endian CPU architecture,
            // the pixel bytes are reversed BB GG RR 00 instead.

            Green := ((Y + YOffset) % 256);
            Blue := (X + XOffset) % 256;
            Pixel.* = Green << 8 | Blue;
            Pixel += 1;
        }
        Row += Pitch;
    }
}

ResizeDIBSection :: (Width: s32, Height: s32) {
    BitmapWidth = min(Width, MaxBitmapWidth);
    BitmapHeight = min(Height, MaxBitmapHeight);

    #if MemoryStrategy == .REALLOC {
        if BitmapMemory VirtualFree(BitmapMemory, 0, MEM_RELEASE);
        BitmapMemory = VirtualAlloc(null, xx (BitmapWidth * BitmapHeight * BytesPerPixel), MEM_COMMIT, PAGE_READWRITE);
    }

    BitmapInfo.bmiHeader = {
        biSize = xx size_of(BITMAPINFOHEADER),
        biWidth = BitmapWidth,
        biHeight = -BitmapHeight,
        biPlanes = 1,
        biBitCount = 32,
        biCompression = BI_RGB,
    };

    // TODO: Clear this to black.
}
UpdateWindow :: (DeviceContext: HDC, WindowRect: *RECT, X: s32, Y: s32, Width: s32, Height: s32) {
    WindowWidth := WindowRect.right - WindowRect.left;
    WindowHeight := WindowRect.bottom - WindowRect.top;
    StretchDIBits(
        DeviceContext,
        0, 0, BitmapWidth, BitmapHeight,
        0, 0, WindowWidth, WindowHeight,
        // X, Y, Width, Height,
        // X, Y, Width, Height,
        BitmapMemory,
        *BitmapInfo,
        DIB_RGB_COLORS,
        SRCCOPY,
    );
}

MainWindowCallback :: (Window: HWND, Message: u32, WParam: WPARAM, LParam: LPARAM) -> s64 #c_call {
    push_context CallbackContext.* {
        Result: s64;
        if Message == {
            case WM_SIZE; {
                    using ClientRect: RECT;
                    GetClientRect(Window, *ClientRect);
                    Width := right - left;
                    Height := bottom - top;
                    ResizeDIBSection(Width, Height);
            }
            case WM_DESTROY; {
                    // TO-DO: Handle this with as an error - recreate window?
                    Running = false;
            }
            case WM_CLOSE; {
                    // TO-DO: Handle this with a message to the user.
                    Running = false;
            }
            case WM_ACTIVATEAPP; {
                    OutputDebugStringA("WM_ACTIVATEAPP\n");
            }
            case WM_PAINT; {
                    Paint: PAINTSTRUCT;
                    DeviceContext := BeginPaint(Window, *Paint);
                    defer EndPaint(Window, *Paint);

                    using Paint.rcPaint;
                    X := left;
                    Y := top;
                    Width := right - left;
                    Height := bottom - top;

                    ClientRect: RECT;
                    GetClientRect(Window, *ClientRect);

                    UpdateWindow(DeviceContext, *ClientRect, X, Y, Width, Height);
            }
            case; {
                    // OutputDebugStringA("default\n");
                    Result = DefWindowProcW(Window, Message, WParam, LParam);
            }
        }
        return Result;
    }
}

main :: () {
    #if MemoryStrategy == .HEAP_CHUNK BitmapMemory = VirtualAlloc(null, MaxBitmapBytes, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE);
    #if MemoryStrategy == .STATIC BitmapMemory = StaticBitmapMemory.data;
    #if MemoryStrategy == .STACK {
        StackBitmapMemory: [MaxBitmapBytes]u8 = ---;
        BitmapMemory = StackBitmapMemory.data;
    }

    Instance: HINSTANCE;
    GetModuleHandleExA(0, null, *Instance);
    WindowClass: WNDCLASS = {
        // TO-DO: Check if HREDRAW/VREDRAW/OWNDC still matter
        style = CS_OWNDC | CS_HREDRAW | CS_VREDRAW,
        lpfnWndProc = MainWindowCallback,
        hInstance = Instance,
        lpszClassName = utf8_to_wide("HandmadeHeroWindowClass")
    };

    CallbackContext = *context;

    if RegisterClassW(WindowClass) {
        Window := CreateWindowExW(
            0,
            WindowClass.lpszClassName,
            utf8_to_wide("Handmade Hero"),
            WS_OVERLAPPEDWINDOW|WS_VISIBLE,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            1280,
            768,
            null,
            null,
            WindowClass.hInstance,
            null
        );
        if Window {
            Running = true;
            XOffset, YOffset: u32;
            while Running {
                Message: MSG;
                while PeekMessageW(*Message, null, 0, 0, PM_REMOVE) {
                    if Message.message == WM_QUIT {
                        Running = false;
                    }

                    TranslateMessage(*Message);
                    DispatchMessageW(*Message);
               }

                RenderWeirdGradient(XOffset, YOffset);

                {
                    DeviceContext := GetDC(Window);
                    defer ReleaseDC(Window, DeviceContext);
                    WindowRect: RECT;
                    GetClientRect(Window, *WindowRect);
                    WindowWidth := WindowRect.right - WindowRect.left;
                    WindowHeight := WindowRect.bottom - WindowRect.top;
                    UpdateWindow(DeviceContext, *WindowRect, 0, 0, WindowWidth, WindowHeight);
                }

                XOffset += 1;
            }
        } else {
            // TO-DO: logging
        }
    } else {
        // TO-DO: logging
    }
}
