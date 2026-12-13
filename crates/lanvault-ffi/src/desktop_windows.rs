//! Windows primary-monitor capture and input for one explicitly approved session.
//! No listener, service, keyboard hook or persistent capture worker lives here.
//! Desktop handles and device contexts belong to the calling thread for one call.

use std::mem::{size_of, zeroed};
use std::ptr::null_mut;

use anyhow::{bail, ensure, Result};
use jpeg_encoder::{ColorType, Encoder};
use lanvault_server::web::desktop::DesktopInput;
use windows_sys::Win32::{
    Foundation::{CloseHandle, HANDLE, HWND, POINT},
    Graphics::Gdi::*,
    Security::{GetTokenInformation, TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY},
    System::{
        RemoteDesktop::{ProcessIdToSessionId, WTSGetActiveConsoleSessionId},
        StationsAndDesktops::*,
        Threading::{GetCurrentProcess, GetCurrentThreadId, OpenProcessToken},
    },
    UI::{Input::KeyboardAndMouse::*, WindowsAndMessaging::*},
};

pub(crate) struct Frame {
    pub jpeg: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

pub(crate) struct DesktopSession {
    // Only the numeric window identity crosses threads. Revalidate on each call.
    host: usize,
    held: Vec<Control>,
}

impl DesktopSession {
    /// Before advertising availability, require a visible local runner. Polls
    /// may arrive when a different app has focus; only consent requires focus.
    pub(crate) fn host_visible() -> bool {
        if !ordinary_desktop() || !unelevated() {
            return false;
        }
        unsafe extern "system" fn visit(window: HWND, state: isize) -> i32 {
            if is_host_window(window) {
                // EnumWindows invokes this callback synchronously.
                unsafe { *(state as *mut bool) = true };
                return 0;
            }
            1
        }
        let mut visible = false;
        unsafe { EnumWindows(Some(visit), (&mut visible as *mut bool) as isize) };
        visible
    }

    /// Called only by the local Flutter consent path, never by a network request.
    pub(crate) fn open() -> Result<Self> {
        ensure!(
            ordinary_desktop() && unelevated(),
            "需要普通权限的本机交互桌面"
        );
        let window = unsafe { GetForegroundWindow() };
        ensure!(is_host_window(window), "请在 EveryoneNAS 前台确认共享");
        Ok(Self {
            host: window as usize,
            held: Vec::new(),
        })
    }

    fn check_visible(&mut self) -> Result<()> {
        let host = self.host as HWND;
        if !ordinary_desktop() || !is_host_window(host) {
            self.host = 0;
            self.release_all();
            bail!("本地共享窗口不可见或桌面已切换，请重新授权");
        }
        Ok(())
    }

    pub(crate) fn capture(&mut self) -> Result<Frame> {
        self.check_visible()?;
        // A local focus change can happen without another viewer input event.
        if !self.held.is_empty()
            && window_process(unsafe { GetForegroundWindow() }) == Some(std::process::id())
        {
            self.release_all();
        }
        let (width, height) = primary_size()?;
        let (w, h) = frame_size(width, height);
        let pixels = capture_primary(width, height, w, h)?;
        let frame = encode_frame(&pixels, w, h)?;
        self.check_visible()?;
        Ok(frame)
    }

    pub(crate) fn input(&mut self, event: DesktopInput) -> Result<()> {
        self.check_visible()?;
        let foreground = window_process(unsafe { GetForegroundWindow() });
        let own_focus = foreground.is_none() || foreground == Some(std::process::id());
        let mut events = Vec::with_capacity(2);
        let mut transition = None;
        match event {
            DesktopInput::Key { key, down } => {
                if own_focus {
                    self.release_all();
                    return Ok(());
                }
                let control = Control::Key(key_code(&key)?);
                transition = Some((control, down));
            }
            pointer => {
                let (x, y, wheel) = match pointer {
                    DesktopInput::Move { x, y } => (x, y, None),
                    DesktopInput::Button { x, y, button, down } => {
                        let control = match button.as_str() {
                            "left" => Control::Left,
                            "right" => Control::Right,
                            "middle" => Control::Middle,
                            _ => bail!("不支持该鼠标键"),
                        };
                        transition = Some((control, down));
                        (x, y, None)
                    }
                    DesktopInput::Wheel { x, y, delta } => {
                        ensure!((-1200..=1200).contains(&delta), "滚轮增量超出范围");
                        (x, y, Some(delta))
                    }
                    DesktopInput::Key { .. } => unreachable!(),
                };
                let (width, height) = primary_size()?;
                let (point, movement) = position(x, y, width, height)?;
                let target = window_process(unsafe { WindowFromPoint(point) });
                if target.is_none()
                    || target == Some(std::process::id())
                    || (wheel.is_some() && own_focus)
                {
                    self.release_all();
                    return Ok(());
                }
                events.push(movement);
                if let Some(delta) = wheel {
                    events.push(mouse(0, 0, MOUSEEVENTF_WHEEL, delta as u32));
                }
            }
        }
        if let Some((control, down)) = transition {
            // Never release a key or button that wasn't pressed by this session.
            if !down && !self.held.contains(&control) {
                return Ok(());
            }
            events.push(control.event(down));
        }
        if !send(&events) {
            self.release_all();
            bail!("Windows 未接受远程输入");
        }
        if let Some((control, down)) = transition {
            track(&mut self.held, control, down);
        }
        Ok(())
    }

    pub(crate) fn release_all(&mut self) {
        if self.held.is_empty() || !ordinary_desktop() {
            return;
        }
        // Release in reverse press order so the modifiers come up last.
        self.held.reverse();
        self.held.retain(|c| !send(&[c.event(false)]));
        self.held.reverse();
    }
}

impl Drop for DesktopSession {
    fn drop(&mut self) {
        self.release_all();
    }
}

fn is_host_window(window: HWND) -> bool {
    if window_process(window) != Some(std::process::id())
        || unsafe { IsWindowVisible(window) == 0 || IsIconic(window) != 0 }
    {
        return false;
    }
    let mut class = [0u16; 64];
    let len = unsafe { GetClassNameW(window, class.as_mut_ptr(), class.len() as i32) };
    class
        .iter()
        .take(len as usize)
        .copied()
        .eq("FLUTTER_RUNNER_WIN32_WINDOW".encode_utf16())
}

fn window_process(window: HWND) -> Option<u32> {
    let mut process = 0;
    if window.is_null() || unsafe { GetWindowThreadProcessId(window, &mut process) } == 0 {
        return None;
    }
    Some(process)
}

fn unelevated() -> bool {
    // SAFETY: OpenProcessToken creates one owned query-only handle.
    unsafe {
        let mut token = null_mut();
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) == 0 {
            return false;
        }
        let mut value = TOKEN_ELEVATION { TokenIsElevated: 1 };
        let mut len = 0;
        let ok = GetTokenInformation(
            token,
            TokenElevation,
            (&mut value as *mut TOKEN_ELEVATION).cast(),
            size_of::<TOKEN_ELEVATION>() as u32,
            &mut len,
        );
        CloseHandle(token);
        ok != 0 && value.TokenIsElevated == 0
    }
}

fn is_default(desktop: HANDLE) -> bool {
    let mut name = [0u16; 32];
    if desktop.is_null() {
        return false;
    }
    let ok = unsafe {
        GetUserObjectInformationW(
            desktop,
            UOI_NAME,
            name.as_mut_ptr().cast(),
            size_of_val(&name) as u32,
            null_mut(),
        )
    };
    let end = name.iter().position(|c| *c == 0).unwrap_or(name.len());
    ok != 0 && String::from_utf16_lossy(&name[..end]).eq_ignore_ascii_case("Default")
}

fn ordinary_desktop() -> bool {
    // Do not attach to another desktop/session or try to switch back on lock.
    unsafe {
        let mut session = 0;
        if ProcessIdToSessionId(std::process::id(), &mut session) == 0
            || session == 0
            || session == u32::MAX
            || session != WTSGetActiveConsoleSessionId()
            || !is_default(GetThreadDesktop(GetCurrentThreadId()))
        {
            return false;
        }
        let desktop = OpenInputDesktop(0, 0, DESKTOP_READOBJECTS);
        if desktop.is_null() {
            return false;
        }
        let ordinary = is_default(desktop);
        CloseDesktop(desktop);
        ordinary
    }
}

fn primary_size() -> Result<(i32, i32)> {
    let (width, height) = unsafe { (GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN)) };
    ensure!(width > 0 && height > 0, "主屏幕不可用");
    Ok((width, height))
}

fn frame_size(width: i32, height: i32) -> (i32, i32) {
    let scale = (1440.0 / f64::from(width.max(height))).min(1.0);
    let scaled = |v| (f64::from(v) * scale).round().max(1.0) as i32;
    (scaled(width), scaled(height))
}

struct Surface {
    screen: HDC,
    memory: HDC,
    bitmap: HBITMAP,
}

impl Drop for Surface {
    fn drop(&mut self) {
        // Delete the memory DC first so no bitmap is selected on error paths.
        unsafe {
            if !self.memory.is_null() {
                DeleteDC(self.memory);
            }
            if !self.bitmap.is_null() {
                DeleteObject(self.bitmap);
            }
            if !self.screen.is_null() {
                ReleaseDC(null_mut(), self.screen);
            }
        }
    }
}

fn capture_primary(width: i32, height: i32, w: i32, h: i32) -> Result<Vec<u8>> {
    // SAFETY: handles are local to this synchronous function; Surface owns
    // every successful allocation. 32-bit scanlines need no alignment padding.
    unsafe {
        let mut dc = Surface {
            screen: GetDC(null_mut()),
            memory: null_mut(),
            bitmap: null_mut(),
        };
        ensure!(!dc.screen.is_null(), "主屏幕无法读取");
        dc.memory = CreateCompatibleDC(dc.screen);
        dc.bitmap = CreateCompatibleBitmap(dc.screen, w, h);
        ensure!(
            !dc.memory.is_null() && !dc.bitmap.is_null(),
            "无法创建共享画布"
        );
        let previous = SelectObject(dc.memory, dc.bitmap);
        ensure!(!previous.is_null(), "共享画布不可用");
        SetStretchBltMode(dc.memory, HALFTONE);
        SetBrushOrgEx(dc.memory, 0, 0, null_mut());
        ensure!(
            StretchBlt(
                dc.memory,
                0,
                0,
                w,
                h,
                dc.screen,
                0,
                0,
                width,
                height,
                SRCCOPY | CAPTUREBLT
            ) != 0,
            "读取主屏幕失败"
        );

        let mut cursor: CURSORINFO = zeroed();
        cursor.cbSize = size_of::<CURSORINFO>() as u32;
        if GetCursorInfo(&mut cursor) != 0 && cursor.flags == CURSOR_SHOWING {
            let mut icon: ICONINFO = zeroed();
            if GetIconInfo(cursor.hCursor, &mut icon) != 0 {
                DrawIconEx(
                    dc.memory,
                    (cursor.ptScreenPos.x - icon.xHotspot as i32) * w / width,
                    (cursor.ptScreenPos.y - icon.yHotspot as i32) * h / height,
                    cursor.hCursor,
                    (GetSystemMetrics(SM_CXCURSOR) * w / width).max(1),
                    (GetSystemMetrics(SM_CYCURSOR) * h / height).max(1),
                    0,
                    null_mut(),
                    DI_NORMAL,
                );
                if !icon.hbmMask.is_null() {
                    DeleteObject(icon.hbmMask);
                }
                if !icon.hbmColor.is_null() {
                    DeleteObject(icon.hbmColor);
                }
            }
        }
        SelectObject(dc.memory, previous);
        let mut info: BITMAPINFO = zeroed();
        info.bmiHeader.biSize = size_of::<BITMAPINFOHEADER>() as u32;
        info.bmiHeader.biWidth = w;
        info.bmiHeader.biHeight = -h;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = BI_RGB;
        let mut pixels = vec![0u8; (w * h * 4) as usize];
        ensure!(
            GetDIBits(
                dc.memory,
                dc.bitmap,
                0,
                h as u32,
                pixels.as_mut_ptr().cast(),
                &mut info,
                DIB_RGB_COLORS
            ) == h,
            "共享帧不完整"
        );
        Ok(pixels)
    }
}

fn encode_frame(pixels: &[u8], w: i32, h: i32) -> Result<Frame> {
    ensure!(
        (1..=1440).contains(&w) && (1..=1440).contains(&h) && pixels.len() == (w * h * 4) as usize,
        "共享帧尺寸异常"
    );
    let mut jpeg = Vec::new();
    Encoder::new(&mut jpeg, 75).encode(pixels, w as u16, h as u16, ColorType::Bgra)?;
    Ok(Frame {
        jpeg,
        width: w as u32,
        height: h as u32,
    })
}

fn position(x: f64, y: f64, width: i32, height: i32) -> Result<(POINT, INPUT)> {
    ensure!(
        (0.0..=1.0).contains(&x) && (0.0..=1.0).contains(&y),
        "指针超出主屏幕"
    );
    let point = POINT {
        x: (x * (width - 1) as f64).round() as i32,
        y: (y * (height - 1) as f64).round() as i32,
    };
    // Address the middle of the exact pixel checked with WindowFromPoint.
    let absolute = |v: i32, extent: i32| ((v as f64 + 0.5) * 65536.0 / extent as f64) as i32;
    Ok((
        point,
        mouse(
            absolute(point.x, width),
            absolute(point.y, height),
            MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE,
            0,
        ),
    ))
}

fn send(events: &[INPUT]) -> bool {
    // The OS enforces the caller's integrity level. Failure ends this input.
    unsafe {
        SendInput(
            events.len() as u32,
            events.as_ptr(),
            size_of::<INPUT>() as i32,
        ) == events.len() as u32
    }
}

fn mouse(dx: i32, dy: i32, flags: MOUSE_EVENT_FLAGS, data: u32) -> INPUT {
    INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 {
            mi: MOUSEINPUT {
                dx,
                dy,
                mouseData: data,
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Control {
    Left,
    Right,
    Middle,
    Key(VIRTUAL_KEY),
}

fn track(held: &mut Vec<Control>, control: Control, down: bool) {
    if !down {
        held.retain(|item| *item != control);
    } else if !held.contains(&control) {
        held.push(control);
    }
}

impl Control {
    fn event(self, down: bool) -> INPUT {
        let (press, release) = match self {
            Self::Left => (MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP),
            Self::Right => (MOUSEEVENTF_RIGHTDOWN, MOUSEEVENTF_RIGHTUP),
            Self::Middle => (MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP),
            Self::Key(vk) => {
                let mut flags = if down { 0 } else { KEYEVENTF_KEYUP };
                if matches!(
                    vk,
                    VK_RCONTROL
                        | VK_RMENU
                        | VK_UP
                        | VK_DOWN
                        | VK_LEFT
                        | VK_RIGHT
                        | VK_PRIOR
                        | VK_NEXT
                        | VK_HOME
                        | VK_END
                        | VK_INSERT
                        | VK_DELETE
                ) {
                    flags |= KEYEVENTF_EXTENDEDKEY;
                }
                return INPUT {
                    r#type: INPUT_KEYBOARD,
                    Anonymous: INPUT_0 {
                        ki: KEYBDINPUT {
                            wVk: vk,
                            wScan: 0,
                            dwFlags: flags,
                            time: 0,
                            dwExtraInfo: 0,
                        },
                    },
                };
            }
        };
        mouse(0, 0, if down { press } else { release }, 0)
    }
}

// DOM codes only: no arbitrary scan codes, Windows key or shell commands.
fn key_code(code: &str) -> Result<VIRTUAL_KEY> {
    if let Some([letter @ b'A'..=b'Z']) = code.as_bytes().strip_prefix(b"Key") {
        return Ok(*letter as u16);
    }
    if let Some([digit @ b'0'..=b'9']) = code.as_bytes().strip_prefix(b"Digit") {
        return Ok(*digit as u16);
    }
    if let Some(number) = code.strip_prefix('F').and_then(|s| s.parse::<u16>().ok()) {
        if (1..=12).contains(&number) && code == format!("F{number}") {
            return Ok(VK_F1 + number - 1);
        }
    }
    Ok(match code {
        "Enter" => VK_RETURN,
        "Backspace" => VK_BACK,
        "Space" => VK_SPACE,
        "Tab" => VK_TAB,
        "Escape" => VK_ESCAPE,
        "ShiftLeft" => VK_LSHIFT,
        "ShiftRight" => VK_RSHIFT,
        "ControlLeft" => VK_LCONTROL,
        "ControlRight" => VK_RCONTROL,
        "AltLeft" => VK_LMENU,
        "AltRight" => VK_RMENU,
        "ArrowUp" => VK_UP,
        "ArrowDown" => VK_DOWN,
        "ArrowLeft" => VK_LEFT,
        "ArrowRight" => VK_RIGHT,
        "Home" => VK_HOME,
        "End" => VK_END,
        "PageUp" => VK_PRIOR,
        "PageDown" => VK_NEXT,
        "Insert" => VK_INSERT,
        "Delete" => VK_DELETE,
        "Minus" => VK_OEM_MINUS,
        "Equal" => VK_OEM_PLUS,
        "BracketLeft" => VK_OEM_4,
        "BracketRight" => VK_OEM_6,
        "Backslash" => VK_OEM_5,
        "Semicolon" => VK_OEM_1,
        "Quote" => VK_OEM_7,
        "Backquote" => VK_OEM_3,
        "Comma" => VK_OEM_COMMA,
        "Period" => VK_OEM_PERIOD,
        "Slash" => VK_OEM_2,
        _ => bail!("不支持该按键"),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn synthetic_bgra_frame_encodes_and_preserves_aspect() {
        assert_eq!(frame_size(3840, 2160), (1440, 810));
        assert_eq!(frame_size(2160, 3840), (810, 1440));
        assert_eq!(frame_size(640, 480), (640, 480));
        let pixels = [50, 100, 200, 0].repeat(17 * 11);
        let frame = encode_frame(&pixels, 17, 11).unwrap();
        assert_eq!((frame.width, frame.height), (17, 11));
        assert!(frame.jpeg.starts_with(&[0xff, 0xd8]));
        assert!(frame.jpeg.ends_with(&[0xff, 0xd9]));
        assert!(encode_frame(&pixels[1..], 17, 11).is_err());
    }

    #[test]
    fn synthetic_normalized_positions_match_the_checked_pixel() {
        for (x, y) in [(0.0, 1.0), (1.0, 0.0), (0.5, 0.5), (0.123, 0.456)] {
            let (pt, event) = position(x, y, 1920, 1080).unwrap();
            assert_eq!(event.r#type, INPUT_MOUSE);
            let mi = unsafe { event.Anonymous.mi };
            assert_eq!(mi.dx * 1920 / 65536, pt.x);
            assert_eq!(mi.dy * 1080 / 65536, pt.y);
        }
        assert!(position(f64::NAN, 0.0, 1920, 1080).is_err());
        assert!(position(1.1, 0.0, 1920, 1080).is_err());
    }

    #[test]
    fn controls_track_only_session_presses() {
        fn assert_send<T: Send>() {}
        assert_send::<DesktopSession>();
        assert_eq!(key_code("KeyZ").unwrap(), VK_Z);
        assert_eq!(key_code("Digit7").unwrap(), VK_7);
        assert_eq!(key_code("F12").unwrap(), VK_F12);
        assert!(key_code("F13").is_err());
        assert!(key_code("MetaLeft").is_err());
        assert!(key_code("Keya").is_err());
        let key = Control::Key(key_code("ArrowLeft").unwrap());
        let mut held = vec![];
        track(&mut held, key, true);
        track(&mut held, key, true);
        track(&mut held, Control::Right, true);
        assert_eq!(held, [key, Control::Right]);
        let release = key.event(false);
        let flags = unsafe { release.Anonymous.ki.dwFlags };
        assert_eq!(flags, KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP);
        track(&mut held, key, false);
        assert_eq!(held, [Control::Right]);
    }
}
