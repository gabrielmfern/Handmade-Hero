#import "Basic";
#import "Windows";
#import "Windows_Utf8";
#import "Flat_Pool";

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
offscreen_buffer :: struct {
    Info: BITMAPINFO;
    Memory: *void;
    Width: s32;
    Height: s32;
    Pitch: s32;

    BytesPerPixel :: 4;
};
GlobalBackBuffer: offscreen_buffer;
CallbackContext: *#Context;

window_dimension :: struct {
    Width: s32;
    Height: s32;
}
GetWindowDimension :: (Window: HWND) -> window_dimension {
    using ClientRect: RECT;
    GetClientRect(Window, *ClientRect);
    Width := right - left;
    Height := bottom - top;
    return {Width, Height};
}

RenderWeirdGradient :: (using Buffer: offscreen_buffer, XOffset: u32, YOffset: u32) {
    Row := cast(*u8) Memory;
    for Y: 0..cast(u32)Height - 1 {
        Pixel := cast(*u32) Row;
        for X: 0..cast(u32)Width - 1 {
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

ResizeDIBSection :: (Buffer: *offscreen_buffer, Width: s32, Height: s32) {
    // TO-DO: Bulletproof this.
    // Maybe don't free first, free after, then free first if that fails.

    if Buffer.Memory {
        VirtualFree(Buffer.Memory, 0, MEM_RELEASE);
    }
    Buffer.Width = Width;
    Buffer.Height = Height;
    Buffer.Pitch = Buffer.Width * Buffer.BytesPerPixel;

    Buffer.Info.bmiHeader = {
        biSize = xx size_of(BITMAPINFOHEADER),
        biWidth = Buffer.Width,
        biHeight = -Buffer.Height,
        biPlanes = 1,
        biBitCount = 32,
        biCompression = BI_RGB,
    };
    BitmapMemorySize: u64 = xx ((Buffer.Width * Buffer.Height) * Buffer.BytesPerPixel);
    Buffer.Memory = VirtualAlloc(null, BitmapMemorySize, MEM_COMMIT, PAGE_READWRITE);

    // TODO: Clear this to black.
}
DisplayBufferInWindow :: (
    Buffer: offscreen_buffer,
    DeviceContext: HDC,
    WindowDimension: window_dimension,
    X: s32,
    Y: s32,
    Width: s32,
    Height: s32
) {
    // TO-DO: Correct the aspect ratio here - everything is currenlty being squashed.
    StretchDIBits(
        DeviceContext,
        0, 0, WindowDimension.Width, WindowDimension.Height,
        0, 0, Buffer.Width, Buffer.Height,
        Buffer.Memory,
        *Buffer.Info,
        DIB_RGB_COLORS,
        SRCCOPY,
    );
}

MainWindowCallback :: (Window: HWND, Message: u32, WParam: WPARAM, LParam: LPARAM) -> s64 #c_call {
    push_context CallbackContext.* {
        Result: s64;
        if Message == {
            case WM_SIZE; {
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

                WindowDimension := GetWindowDimension(Window);
                DisplayBufferInWindow(GlobalBackBuffer, DeviceContext, WindowDimension, X, Y, Width, Height);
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
    Instance: HINSTANCE;
    GetModuleHandleExA(0, null, *Instance);
    WindowClass: WNDCLASS = {
        style = CS_HREDRAW | CS_VREDRAW,
        lpfnWndProc = MainWindowCallback,
        hInstance = Instance,
        lpszClassName = utf8_to_wide("HandmadeHeroWindowClass")
    };
    ResizeDIBSection(*GlobalBackBuffer, 1280, 720);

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

                RenderWeirdGradient(GlobalBackBuffer, XOffset, YOffset);

                {
                    DeviceContext := GetDC(Window);
                    defer ReleaseDC(Window, DeviceContext);
                    WindowDimension := GetWindowDimension(Window);
                    DisplayBufferInWindow(
                        GlobalBackBuffer,
                        DeviceContext,
                        WindowDimension,
                        0,
                        0,
                        WindowDimension.Width,
                        WindowDimension.Height
                    );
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
