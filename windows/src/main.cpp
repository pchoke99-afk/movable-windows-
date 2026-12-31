// Movable Windows for Windows: the Mac app's shortcuts, edge snapping and remembered sizes.
//
// Two threads. The hook thread only decides whether a key or click is ours and posts a message;
// the main thread moves windows. A slow app can therefore never hold up typing.
// Title-bar drags are followed with accessibility events and a timer that runs only during a drag,
// so there is no mouse hook unless Ctrl + Win is held.
#define NOMINMAX
#include <windows.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <atomic>
#include <map>
#include <string>
#include <thread>
#include "layout.h"

using namespace mw;

namespace {

constexpr wchar_t kClass[] = L"MovableWindowsMain", kOverlay[] = L"MovableWindowsOverlay";
constexpr wchar_t kReg[] = L"Software\\MovableWindows";
constexpr wchar_t kRun[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr ULONG_PTR kOurs = 0x4D57494E;  // marks the keys we send ourselves
enum : UINT { WM_TRAY = WM_APP + 1, WM_ACTION, WM_GRAB, WM_GRABMOVE, WM_GRABEND, WM_SHOWICON };
enum : UINT { HT_MOUSEHOOK = WM_APP + 50 };
enum : UINT_PTR { T_DRAG = 1, T_SETTLE, T_TOAST };

HWND g_main;
HINSTANCE g_inst;
DWORD g_hookThread;

// ---- Settings --------------------------------------------------------------------------------

struct Toggle { const wchar_t* key; const wchar_t* title; std::atomic<bool> on; };
Toggle g_snap{L"snapOnDrag", L"Snap When Dragging to Screen Edges", true};
Toggle g_learn{L"learnSizes", L"Remember Sizes I Resize With the Mouse", true};
Toggle g_unsnap{L"unsnapRestore", L"Restore Size When Dragging Out of a Snap", true};
Toggle g_modDrag{L"modifierDrag", L"Ctrl+Win-Drag to Move, Ctrl+Alt+Win-Drag to Resize", true};
Toggle g_across{L"moveAcrossDisplays", L"Repeat Left/Right Half Moves to Next Display", true};
Toggle g_menuKey{L"menuKeyIsRightCtrl", L"Menu Key Counts as Right Ctrl", true};
Toggle g_hideIcon{L"hideIcon", L"", false};
Toggle* const g_toggles[] = {&g_snap, &g_learn, &g_unsnap, &g_modDrag, &g_across, &g_menuKey};

std::map<Action, Rect> g_learned;

void saveToggle(const Toggle& t) {
    DWORD v = t.on;
    RegSetKeyValueW(HKEY_CURRENT_USER, kReg, t.key, REG_DWORD, &v, sizeof v);
}

std::wstring learnedKey(Action a) { return L"learned." + std::to_wstring(static_cast<int>(a)); }

void setLearned(Action a, const Rect* r) {
    if (r) {
        g_learned[a] = *r;
        RegSetKeyValueW(HKEY_CURRENT_USER, kReg, learnedKey(a).c_str(), REG_BINARY, r, sizeof *r);
    } else {
        g_learned.erase(a);
        RegDeleteKeyValueW(HKEY_CURRENT_USER, kReg, learnedKey(a).c_str());
    }
}

void loadSettings() {
    auto load = [](Toggle& t) {
        DWORD v = 0, n = sizeof v;
        if (!RegGetValueW(HKEY_CURRENT_USER, kReg, t.key, RRF_RT_REG_DWORD, nullptr, &v, &n)) t.on = v != 0;
    };
    for (auto* t : g_toggles) load(*t);
    load(g_hideIcon);
    for (auto& i : actions()) {
        Rect r;
        DWORD n = sizeof r;
        if (!isPositional(i.action)) continue;
        if (RegGetValueW(HKEY_CURRENT_USER, kReg, learnedKey(i.action).c_str(), RRF_RT_REG_BINARY, nullptr, &r, &n)) continue;
        // ignore anything that isn't a sensible fraction of a screen
        if (n == sizeof r && r.x >= 0 && r.y >= 0 && r.w > 0 && r.h > 0 && r.right() <= 1.01 && r.bottom() <= 1.01)
            g_learned[i.action] = r;
    }
}

std::wstring exePath() {
    wchar_t p[MAX_PATH * 2];
    DWORD n = GetModuleFileNameW(nullptr, p, ARRAYSIZE(p));
    return L"\"" + std::wstring(p, n) + L"\"";
}

bool startsWithWindows() {
    wchar_t v[MAX_PATH * 2 + 2];
    DWORD n = sizeof v;
    return !RegGetValueW(HKEY_CURRENT_USER, kRun, L"MovableWindows", RRF_RT_REG_SZ, nullptr, v, &n) && exePath() == v;
}

void toggleStartup() {
    if (startsWithWindows()) {
        RegDeleteKeyValueW(HKEY_CURRENT_USER, kRun, L"MovableWindows");
    } else {
        auto p = exePath();
        RegSetKeyValueW(HKEY_CURRENT_USER, kRun, L"MovableWindows", REG_SZ, p.c_str(), DWORD((p.size() + 1) * sizeof(wchar_t)));
    }
}

// ---- Displays --------------------------------------------------------------------------------

struct Display { HMONITOR id; Rect frame, usable; double scale; };

Rect fromRECT(const RECT& r) { return {double(r.left), double(r.top), double(r.right - r.left), double(r.bottom - r.top)}; }

/// All displays, left to right.
std::vector<Display> displays() {
    std::vector<Display> list;
    EnumDisplayMonitors(nullptr, nullptr, [](HMONITOR m, HDC, LPRECT, LPARAM p) -> BOOL {
        MONITORINFO mi{sizeof mi};
        if (!GetMonitorInfoW(m, &mi)) return TRUE;
        using GetDpi = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
        static auto getDpi = reinterpret_cast<GetDpi>(reinterpret_cast<void*>(
            GetProcAddress(LoadLibraryExW(L"shcore.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32), "GetDpiForMonitor")));
        UINT dx = 96, dy = 96;
        if (getDpi) getDpi(m, 0, &dx, &dy);
        reinterpret_cast<std::vector<Display>*>(p)->push_back({m, fromRECT(mi.rcMonitor), fromRECT(mi.rcWork), dx / 96.0});
        return TRUE;
    }, reinterpret_cast<LPARAM>(&list));
    std::sort(list.begin(), list.end(), [](auto& a, auto& b) {
        return a.frame.x != b.frame.x ? a.frame.x < b.frame.x : a.frame.y < b.frame.y;
    });
    return list;
}

int indexOf(const std::vector<Display>& list, HMONITOR m) {
    for (size_t i = 0; i < list.size(); ++i) if (list[i].id == m) return int(i);
    return -1;
}

int displayOf(const std::vector<Display>& list, const Rect& r) {
    RECT rc{LONG(r.x), LONG(r.y), LONG(r.right()), LONG(r.bottom())};
    return indexOf(list, MonitorFromRect(&rc, MONITOR_DEFAULTTONEAREST));
}

// ---- Windows ---------------------------------------------------------------------------------

std::wstring className(HWND h) {
    wchar_t c[128];
    return std::wstring(c, GetClassNameW(h, c, ARRAYSIZE(c)));
}

/// An ordinary app window, not the desktop, the taskbar, a menu or a tool palette.
bool isStandard(HWND h) {
    if (!h || !IsWindowVisible(h) || IsIconic(h) || GetAncestor(h, GA_ROOT) != h) return false;
    if (GetWindowThreadProcessId(h, nullptr) == GetCurrentThreadId()) return false;
    const LONG style = GetWindowLongW(h, GWL_STYLE), ex = GetWindowLongW(h, GWL_EXSTYLE);
    if ((ex & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE)) || !(style & (WS_CAPTION | WS_THICKFRAME))) return false;
    DWORD cloaked = 0;
    DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof cloaked);
    if (cloaked) return false;
    const auto c = className(h);
    return c != L"Progman" && c != L"WorkerW" && c != L"Shell_TrayWnd" && c != L"Shell_SecondaryTrayWnd";
}

/// The frame you can see. GetWindowRect also counts the invisible resize borders.
std::optional<Rect> frameOf(HWND h) {
    RECT r;
    if (SUCCEEDED(DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, &r, sizeof r)) && r.right > r.left) return fromRECT(r);
    if (GetWindowRect(h, &r)) return fromRECT(r);
    return std::nullopt;
}

bool resizable(HWND h) { return GetWindowLongW(h, GWL_STYLE) & WS_THICKFRAME; }

void setFrame(HWND h, const Rect& want) {
    // The second pass corrects apps that rescale themselves when they reach another display.
    for (int pass = 0; pass < 2; ++pass) {
        RECT outer, seen;
        if (IsHungAppWindow(h) || !GetWindowRect(h, &outer)) return;
        if (FAILED(DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, &seen, sizeof seen))) seen = outer;
        if (closeTo(fromRECT(seen), want, 1)) return;
        const int l = seen.left - outer.left, t = seen.top - outer.top, r = outer.right - seen.right, b = outer.bottom - seen.bottom;
        SetWindowPos(h, nullptr, int(want.x) - l, int(want.y) - t, int(want.w) + l + r, int(want.h) + t + b,
                     SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER | (resizable(h) ? 0 : SWP_NOSIZE));
    }
}

void keepInside(HWND h, const Rect& usable) {
    if (auto f = frameOf(h)) {
        const Rect k = mw::keepInside(*f, usable);
        if (!closeTo(k, *f, 1)) setFrame(h, k);
    }
}

// ---- Overlay: the snap preview and the "Saved" note -------------------------------------------

HWND g_preview, g_toast;
std::wstring g_toastText;

LRESULT CALLBACK overlayProc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_PAINT) {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(h, &ps);
        RECT r;
        GetClientRect(h, &r);
        HBRUSH back = CreateSolidBrush(h == g_toast ? RGB(32, 32, 34) : RGB(210, 214, 220));
        FillRect(dc, &r, back);
        DeleteObject(back);
        if (h == g_toast) {
            HFONT font = CreateFontW(-MulDiv(14, GetDpiForWindow(h), 96), 0, 0, 0, FW_SEMIBOLD, 0, 0, 0, DEFAULT_CHARSET, 0, 0,
                                     CLEARTYPE_QUALITY, 0, L"Segoe UI");
            HGDIOBJ old = SelectObject(dc, font);
            SetBkMode(dc, TRANSPARENT);
            SetTextColor(dc, RGB(245, 245, 245));
            DrawTextW(dc, g_toastText.c_str(), -1, &r, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
            SelectObject(dc, old);
            DeleteObject(font);
        }
        EndPaint(h, &ps);
        return 0;
    }
    return DefWindowProcW(h, m, w, l);
}

HWND makeOverlay(BYTE alpha) {
    HWND h = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
                             kOverlay, L"", WS_POPUP, 0, 0, 10, 10, nullptr, nullptr, g_inst, nullptr);
    SetLayeredWindowAttributes(h, 0, alpha, LWA_ALPHA);
    const int round = 2;  // DWMWCP_ROUND, ignored before Windows 11
    DwmSetWindowAttribute(h, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, &round, sizeof round);
    return h;
}

void showPreview(const Rect* r) {
    if (!r) { ShowWindow(g_preview, SW_HIDE); return; }
    SetWindowPos(g_preview, HWND_TOPMOST, int(r->x) + 4, int(r->y) + 4, int(r->w) - 8, int(r->h) - 8,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

void toast(const std::wstring& text, const Rect& over) {
    g_toastText = text;
    SetWindowPos(g_toast, nullptr, int(over.x), int(over.y), 0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER);
    const double s = GetDpiForWindow(g_toast) / 96.0;
    const int w = int((text.size() * 8.5 + 40) * s), h = int(40 * s);
    SetWindowPos(g_toast, HWND_TOPMOST, int(over.x + (over.w - w) / 2), int(over.y + (over.h - h) / 2), w, h,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
    InvalidateRect(g_toast, nullptr, TRUE);
    SetTimer(g_main, T_TOAST, 1300, nullptr);
}

// ---- Placing windows, and remembering how you like them ---------------------------------------

struct Snap { Action action; Rect frame; };
std::map<HWND, Rect> g_before;   // frame before the first action: Restore and drag-to-unsnap
std::map<HWND, Snap> g_snaps;    // where we last put each window
HWND g_lastWindow, g_settling;
struct Drag { HWND window = nullptr; Rect start; bool moving = false, wasZoomed = false; Action action = Action::None; HMONITOR display = nullptr; } g_drag;
struct Grab { HWND window = nullptr; POINT from{}; Rect start; bool resize = false, left = false, top = false; } g_grab;

void forget(HWND h) { g_snaps.erase(h); g_before.erase(h); }

Rect fractionFor(Action a) {
    if (g_learn.on) if (auto i = g_learned.find(a); i != g_learned.end()) return i->second;
    return *info(a)->fraction;
}

std::optional<Rect> targetFor(Action a, const Rect& cur, const std::vector<Display>& list, int at) {
    const auto& d = list[at];
    if (isPositional(a)) return place(fractionFor(a), d.usable);
    if (a == Action::NextDisplay || a == Action::PreviousDisplay) {
        const int n = int(list.size());
        if (n < 2) return std::nullopt;
        return toDisplay(cur, d.usable, list[(at + (a == Action::NextDisplay ? 1 : n - 1)) % n].usable);
    }
    return relative(a, cur, d.usable, d.scale);
}

/// `before` is the frame Restore goes back to; without it, the window's current frame.
void apply(Action a, HWND h, HMONITOR forced = nullptr, const Rect* before = nullptr) {
    if (!isStandard(h) || IsHungAppWindow(h)) return;
    const auto list = displays();
    auto cur = frameOf(h);
    if (!cur || list.empty()) return;
    int at = forced ? indexOf(list, forced) : displayOf(list, *cur);
    if (at < 0) return;

    if (a == Action::Restore) {
        auto b = g_before.find(h);
        if (IsZoomed(h)) ShowWindow(h, SW_RESTORE);
        if (b != g_before.end()) setFrame(h, b->second);
        forget(h);
        return;
    }

    // Left/Right Half again when it's already there: go to the display on that side.
    if (!forced && g_across.on && (a == Action::LeftHalf || a == Action::RightHalf)) {
        const auto s = g_snaps.find(h);
        const bool there = closeTo(*targetFor(a, *cur, list, at), *cur) ||
                           (s != g_snaps.end() && s->second.action == a && closeTo(s->second.frame, *cur));
        const int next = at + (a == Action::LeftHalf ? -1 : 1);
        if (there && next >= 0 && next < int(list.size())) {
            at = next;
            a = a == Action::LeftHalf ? Action::RightHalf : Action::LeftHalf;
        }
    }

    if (IsZoomed(h)) {
        ShowWindow(h, SW_RESTORE);
        if (auto f = frameOf(h)) cur = f;
    }
    const auto target = targetFor(a, *cur, list, at);
    if (!target) return;
    g_before.try_emplace(h, before ? *before : *cur);

    // Windows' own maximize, so the title-bar button stays right. A remembered size wins over it.
    if (a == Action::Maximize && resizable(h) && !(g_learn.on && g_learned.count(a))) {
        if (displayOf(list, *cur) != at) setFrame(h, toDisplay(*cur, list[displayOf(list, *cur)].usable, list[at].usable));
        ShowWindow(h, SW_MAXIMIZE);
        g_snaps.erase(h);
        return;
    }

    setFrame(h, *target);
    if (!isPositional(a)) { g_snaps.erase(h); return; }
    keepInside(h, list[at].usable);
    g_snaps[h] = {a, frameOf(h).value_or(*target)};
    g_settling = h;                               // some apps adjust themselves a moment later
    SetTimer(g_main, T_SETTLE, 250, nullptr);
}

void settle() {
    KillTimer(g_main, T_SETTLE);
    auto s = g_snaps.find(g_settling);
    if (s == g_snaps.end() || !IsWindow(g_settling)) return;
    if (g_drag.window == g_settling || g_grab.window == g_settling) return;
    // If the app or another program moved it right after the snap, put it back once.
    if (auto f = frameOf(g_settling); f && !closeTo(*f, s->second.frame)) setFrame(g_settling, s->second.frame);
    const auto list = displays();
    if (int at = displayOf(list, s->second.frame); at >= 0) keepInside(g_settling, list[at].usable);
    if (auto f = frameOf(g_settling)) s->second.frame = *f;
}

/// The user resized or nudged a snapped window: that becomes the size for that spot.
void learn(HWND h, const wchar_t* what) {
    auto s = g_snaps.find(h);
    auto f = frameOf(h);
    if (!g_learn.on || s == g_snaps.end() || !f || closeTo(*f, s->second.frame, 2.5)) return;
    const auto list = displays();
    const int at = displayOf(list, *f);
    if (at < 0) return;
    const Rect u = list[at].usable, c = f->intersect(u);
    if (c.w < 50 || c.h < 50) return;
    const Rect frac{(c.x - u.x) / u.w, (c.y - u.y) / u.h, c.w / u.w, c.h / u.h};
    setLearned(s->second.action, &frac);
    s->second.frame = *f;
    toast(std::wstring(L"Saved ") + what + L" for " + info(s->second.action)->title, *f);
}

/// Still "in" its spot: the pointer is inside the snapped area and the window is on screen.
bool stillInSpot(const Snap& s, const Rect& f, POINT p) {
    if (!s.frame.inset(-8).contains(p.x, p.y)) return false;
    const auto list = displays();
    const int at = displayOf(list, f);
    if (at < 0) return false;
    const Rect u = list[at].usable.inset(-20);
    return f.x >= u.x && f.y >= u.y && f.right() <= u.right() && f.bottom() <= u.bottom();
}

/// The window left its spot: give it back the size it had before, still under the pointer.
void unsnap(HWND h, const Rect& f, POINT p) {
    auto s = g_snaps.find(h);
    auto b = g_before.find(h);
    if (g_unsnap.on && s != g_snaps.end() && b != g_before.end() &&
        (std::abs(s->second.frame.w - f.w) < 3 || std::abs(s->second.frame.h - f.h) < 3)) {
        const double ratio = f.w > 0 ? std::clamp((p.x - f.x) / f.w, 0.0, 1.0) : .5;
        setFrame(h, {std::round(p.x - ratio * b->second.w), f.y, b->second.w, b->second.h});
    }
    forget(h);
}

/// After a move that didn't end at a screen edge.
void finishMove(HWND h) {
    auto s = g_snaps.find(h);
    auto f = frameOf(h);
    if (s == g_snaps.end() || !f) return;
    POINT p;
    GetCursorPos(&p);
    if (g_learn.on && stillInSpot(s->second, *f, p)) learn(h, L"position");
    else unsnap(h, *f, p);
}

// ---- Title-bar drags --------------------------------------------------------------------------

void dragTick() {
    auto f = frameOf(g_drag.window);
    if (!f) return;
    if (!g_drag.moving) {
        // A maximized window shrinks as soon as it is dragged, so size alone doesn't mean "resizing".
        const bool sameSize = std::abs(f->w - g_drag.start.w) < 1 && std::abs(f->h - g_drag.start.h) < 1;
        g_drag.moving = sameSize && !closeTo(*f, g_drag.start, 1);
        if (!g_drag.moving) return;
    }
    POINT p;
    GetCursorPos(&p);
    const auto list = displays();
    const int at = indexOf(list, MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST));
    if (at < 0) return;
    const Action a = g_snap.on ? snapTarget(p.x, p.y, list[at].frame, list[at].scale, g_drag.action) : Action::None;
    if (a == g_drag.action && (a == Action::None || list[at].id == g_drag.display)) return;
    g_drag.action = a;
    g_drag.display = list[at].id;
    if (a == Action::None) { showPreview(nullptr); return; }
    const auto t = targetFor(a, *f, list, at);
    showPreview(t ? &*t : nullptr);
}

void CALLBACK onMoveSize(HWINEVENTHOOK, DWORD event, HWND h, LONG object, LONG, DWORD, DWORD) {
    if (object != OBJID_WINDOW) return;
    if (event == EVENT_SYSTEM_MOVESIZESTART) {
        if (!isStandard(h)) return;
        g_drag = {};
        g_drag.window = h;
        g_drag.start = frameOf(h).value_or(Rect{});
        if (IsZoomed(h)) { forget(h); g_drag.moving = g_drag.wasZoomed = true; }
        SetTimer(g_main, T_DRAG, 15, nullptr);
    } else if (h == g_drag.window) {
        KillTimer(g_main, T_DRAG);
        // Escape cancels a drag: the window is back where it started, so do nothing.
        const auto f = frameOf(h);
        const bool changed = f && !closeTo(*f, g_drag.start, 1);
        if (changed) dragTick();
        const Drag d = g_drag;
        g_drag = {};
        showPreview(nullptr);
        if (!changed) return;
        if (d.moving && d.action != Action::None) apply(d.action, h, d.display, d.wasZoomed ? nullptr : &d.start);
        else if (d.moving) finishMove(h);
        else learn(h, L"size");
    }
}

void CALLBACK onWindowEvent(HWINEVENTHOOK, DWORD event, HWND h, LONG object, LONG child, DWORD, DWORD) {
    if (event == EVENT_SYSTEM_FOREGROUND) { if (isStandard(h)) g_lastWindow = h; }
    else if (object == OBJID_WINDOW && child == CHILDID_SELF) forget(h);
}

// ---- Ctrl + Win drags (main thread) -----------------------------------------------------------

std::atomic<LONG> g_grabX, g_grabY;
std::atomic<bool> g_grabPending;

void grabStart(POINT p, bool resize) {
    HWND h = GetAncestor(WindowFromPoint(p), GA_ROOT);
    g_grab = {};
    if (!isStandard(h) || IsHungAppWindow(h) || (resize && !resizable(h))) return;
    if (IsZoomed(h)) { ShowWindow(h, SW_RESTORE); forget(h); }
    auto f = frameOf(h);
    if (!f) return;
    if (!f->contains(p.x, p.y)) { f->x = p.x - f->w / 2; f->y = p.y - 20; setFrame(h, *f); }
    g_grab = {h, p, *f, resize, p.x < f->x + f->w / 2, p.y < f->y + f->h / 2};
    SetForegroundWindow(h);
}

void grabMove() {
    g_grabPending = false;
    if (!g_grab.window) return;
    const double dx = g_grabX - g_grab.from.x, dy = g_grabY - g_grab.from.y;
    Rect r = g_grab.start;
    if (g_grab.resize) {
        if (g_grab.left) { r.x += dx; r.w -= dx; } else r.w += dx;
        if (g_grab.top) { r.y += dy; r.h -= dy; } else r.h += dy;
        if (r.w < 150 || r.h < 100) return;
    } else {
        r.x += dx;
        r.y += dy;
    }
    setFrame(g_grab.window, r);
}

void grabEnd() {
    grabMove();
    const Grab g = g_grab;
    g_grab = {};
    if (!g.window) return;
    if (g.resize) learn(g.window, L"size");
    else if (auto f = frameOf(g.window); f && !closeTo(*f, g.start, 1)) finishMove(g.window);
}

// ---- Hook thread ------------------------------------------------------------------------------

HHOOK g_mouseHook;
bool g_grabbing;                                   // a Ctrl+Win drag is in progress
bool g_menuHeld, g_menuUsed;                       // the Menu key standing in for Right Ctrl
bool g_swallowed[256];                             // keys whose release we must swallow too

bool held(int vk) { return GetAsyncKeyState(vk) & 0x8000; }

void tap(WORD vk) {
    INPUT in[2]{};
    for (auto& i : in) { i.type = INPUT_KEYBOARD; i.ki.wVk = vk; i.ki.dwExtraInfo = kOurs; }
    in[1].ki.dwFlags = KEYEVENTF_KEYUP;
    SendInput(2, in, sizeof(INPUT));
}

/// A game or video that fills the display keeps every key.
bool fullScreenInFront() {
    HWND h = GetForegroundWindow();
    RECT r;
    MONITORINFO mi{sizeof mi};
    if (!h || (GetWindowLongW(h, GWL_STYLE) & WS_CAPTION) == WS_CAPTION || !GetWindowRect(h, &r)) return false;
    const auto c = className(h);
    if (c == L"Progman" || c == L"WorkerW") return false;
    GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mi);
    return r.left <= mi.rcMonitor.left && r.top <= mi.rcMonitor.top && r.right >= mi.rcMonitor.right && r.bottom >= mi.rcMonitor.bottom;
}

Action actionFor(DWORD vk, bool shift) {
    if (shift) switch (vk) {
        case VK_UP: return Action::MaximizeHeight;
        case VK_LEFT: return Action::PreviousDisplay;
        case VK_RIGHT: return Action::NextDisplay;
        default: return Action::None;
    }
    switch (vk) {
        case VK_LEFT: return Action::LeftHalf;
        case VK_RIGHT: return Action::RightHalf;
        case VK_UP: return Action::TopHalf;
        case VK_DOWN: return Action::BottomHalf;
        case 'U': return Action::TopLeft;
        case 'I': return Action::TopRight;
        case 'J': return Action::BottomLeft;
        case 'K': return Action::BottomRight;
        case 'D': return Action::FirstThird;
        case 'F': return Action::CenterThird;
        case 'G': return Action::LastThird;
        case 'E': return Action::FirstTwoThirds;
        case 'R': return Action::CenterTwoThirds;
        case 'T': return Action::LastTwoThirds;
        case VK_RETURN: return Action::Maximize;
        case VK_OEM_PLUS: case VK_ADD: return Action::Larger;
        case VK_OEM_MINUS: case VK_SUBTRACT: return Action::Smaller;
        case 'C': return Action::Center;
        case VK_BACK: return Action::Restore;
        default: return Action::None;
    }
}

/// True when the key is ours and the app in front must not see it.
bool handleKey(const KBDLLHOOKSTRUCT& k, bool down) {
    const DWORD vk = k.vkCode & 0xFF;

    // Many compact keyboards have a Menu key where Right Ctrl would be. Hold it back while it is
    // down; if it wasn't used for a shortcut, send it on release so right-click menus still open.
    if (vk == VK_APPS && (g_menuHeld || (down && g_menuKey.on && !fullScreenInFront()))) {
        if (down) {
            if (!g_menuHeld) g_menuUsed = false;
            g_menuHeld = true;
        } else {
            g_menuHeld = false;
            if (!g_menuUsed) tap(VK_APPS);
        }
        return true;
    }
    if (!down) {
        const bool ours = g_swallowed[vk];
        g_swallowed[vk] = false;
        return ours;
    }

    const bool rightCtrl = held(VK_RCONTROL) || g_menuHeld;
    if (!rightCtrl || held(VK_LWIN) || held(VK_RWIN)) return false;
    Action a = Action::None;
    const bool alt = held(VK_RMENU);
    if (alt) {
        a = actionFor(vk, held(VK_SHIFT));
    } else if (held(VK_RSHIFT) && !held(VK_LSHIFT) && !held(VK_LMENU) && !held(VK_LCONTROL) && vk >= VK_LEFT && vk <= VK_DOWN) {
        a = actionFor(vk, false);                  // Right Shift + Right Ctrl + arrows: the halves
    }
    if (a == Action::None || fullScreenInFront()) return false;
    g_menuUsed = true;
    if (!g_swallowed[vk]) {                        // ignore key repeat
        g_swallowed[vk] = true;
        if (alt) tap(0xE8);                        // unassigned key: stops Alt from opening the app's menu bar
        PostMessageW(g_main, WM_ACTION, WPARAM(a), 0);
    }
    return true;
}

LRESULT CALLBACK keyHook(int code, WPARAM w, LPARAM l) {
    if (code == HC_ACTION) {
        const auto& k = *reinterpret_cast<KBDLLHOOKSTRUCT*>(l);
        const bool down = w == WM_KEYDOWN || w == WM_SYSKEYDOWN;
        if (k.dwExtraInfo != kOurs) {
            if (handleKey(k, down)) return 1;
            // The mouse hook exists only while Ctrl + Win is held.
            if (k.vkCode == VK_LWIN || k.vkCode == VK_RWIN || k.vkCode == VK_LCONTROL || k.vkCode == VK_RCONTROL)
                PostThreadMessageW(GetCurrentThreadId(), HT_MOUSEHOOK, 0, 0);
        }
    }
    return CallNextHookEx(nullptr, code, w, l);
}

bool ctrlWin() { return held(VK_CONTROL) && (held(VK_LWIN) || held(VK_RWIN)); }

LRESULT CALLBACK mouseHook(int code, WPARAM w, LPARAM l) {
    if (code == HC_ACTION) {
        const auto& m = *reinterpret_cast<MSLLHOOKSTRUCT*>(l);
        if (w == WM_LBUTTONDOWN && ctrlWin() && !held(VK_SHIFT) && !fullScreenInFront()) {
            g_grabbing = true;
            tap(0xE8);                             // stops the Win key from opening Start afterwards
            g_grabX = m.pt.x;
            g_grabY = m.pt.y;
            PostMessageW(g_main, WM_GRAB, held(VK_MENU), MAKELPARAM(m.pt.x, m.pt.y));
            return 1;
        }
        if (g_grabbing && w == WM_MOUSEMOVE) {
            g_grabX = m.pt.x;
            g_grabY = m.pt.y;
            if (!g_grabPending.exchange(true)) PostMessageW(g_main, WM_GRABMOVE, 0, 0);
        }
        if (g_grabbing && w == WM_LBUTTONUP) {
            g_grabbing = false;
            g_grabX = m.pt.x;
            g_grabY = m.pt.y;
            PostMessageW(g_main, WM_GRABEND, 0, 0);
            PostThreadMessageW(GetCurrentThreadId(), HT_MOUSEHOOK, 0, 0);
            return 1;
        }
    }
    return CallNextHookEx(nullptr, code, w, l);
}

void hookThread(HANDLE ready) {
    MSG m;
    PeekMessageW(&m, nullptr, 0, 0, PM_NOREMOVE);
    g_hookThread = GetCurrentThreadId();
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_ABOVE_NORMAL);
    HHOOK keys = SetWindowsHookExW(WH_KEYBOARD_LL, keyHook, g_inst, 0);
    SetEvent(ready);
    while (GetMessageW(&m, nullptr, 0, 0) > 0) {
        if (m.message != HT_MOUSEHOOK) continue;
        const bool want = g_grabbing || (g_modDrag.on && ctrlWin());
        if (want && !g_mouseHook) g_mouseHook = SetWindowsHookExW(WH_MOUSE_LL, mouseHook, g_inst, 0);
        if (!want && g_mouseHook) { UnhookWindowsHookEx(g_mouseHook); g_mouseHook = nullptr; }
    }
    if (g_mouseHook) UnhookWindowsHookEx(g_mouseHook);
    UnhookWindowsHookEx(keys);
}

// ---- Tray icon and menu -----------------------------------------------------------------------

UINT g_taskbarCreated;
HICON g_icon;
constexpr UINT kActionId = 1000, kToggleId = 2000, kForgetId = 3000;
enum : UINT { ID_FORGETALL = 1, ID_STARTUP, ID_HIDE, ID_QUIT };

/// Two panes, like the Mac menu-bar icon, light or dark to suit the taskbar.
HICON makeIcon() {
    const int n = GetSystemMetrics(SM_CXSMICON), line = std::max(1, n / 12);
    DWORD light = 0, size = sizeof light;
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize", L"SystemUsesLightTheme",
                 RRF_RT_REG_DWORD, nullptr, &light, &size);
    const DWORD ink = light ? 0xFF202020 : 0xFFFFFFFF;
    BITMAPINFO bi{};
    bi.bmiHeader = {sizeof(BITMAPINFOHEADER), n, -n, 1, 32, BI_RGB, 0, 0, 0, 0, 0};
    DWORD* px = nullptr;
    HBITMAP color = CreateDIBSection(nullptr, &bi, DIB_RGB_COLORS, reinterpret_cast<void**>(&px), nullptr, 0);
    HBITMAP mask = CreateBitmap(n, n, 1, 1, nullptr);
    const int t = n / 8, b = n - 1 - n / 8, mid = n / 2;
    for (int y = 0; y < n; ++y) for (int x = 0; x < n; ++x) {
        const bool inside = y >= t && y <= b;
        const bool edge = y < t + line || y > b - line || x < line || x >= n - line || (x >= mid - line && x < mid);
        const bool corner = (x == 0 || x == n - 1) && (y == t || y == b);
        px[y * n + x] = inside && !corner && (edge || x < mid) ? ink : 0;
    }
    ICONINFO ii{TRUE, 0, 0, mask, color};
    HICON icon = CreateIconIndirect(&ii);
    DeleteObject(color);
    DeleteObject(mask);
    return icon;
}

void trayIcon(DWORD what) {
    NOTIFYICONDATAW n{sizeof n};
    n.hWnd = g_main;
    n.uID = 1;
    n.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    n.uCallbackMessage = WM_TRAY;
    n.hIcon = g_icon;
    wcscpy_s(n.szTip, L"Movable Windows");
    Shell_NotifyIconW(what, &n);
}

void showMenu() {
    HMENU menu = CreatePopupMenu(), places = CreatePopupMenu(), sizes = CreatePopupMenu();
    for (auto& i : actions()) {
        if (!*i.keys) continue;                    // corner-only spots have no shortcut
        if (i.action == Action::TopLeft || i.action == Action::FirstThird || i.action == Action::Maximize || i.action == Action::NextDisplay)
            AppendMenuW(places, MF_SEPARATOR, 0, nullptr);
        const std::wstring text = std::wstring(i.title) + (g_learned.count(i.action) ? L"  (custom size)" : L"") + L"\t" + i.keys;
        AppendMenuW(places, MF_STRING, kActionId + UINT(i.action), text.c_str());
    }
    for (auto& [a, r] : g_learned) AppendMenuW(sizes, MF_STRING, kForgetId + UINT(a), info(a)->title);
    AppendMenuW(sizes, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(sizes, MF_STRING, ID_FORGETALL, L"Forget All");

    AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(places), L"Move Window  (Right Ctrl + Right Alt + key)");
    AppendMenuW(menu, MF_POPUP | (g_learned.empty() ? MF_GRAYED : 0), reinterpret_cast<UINT_PTR>(sizes), L"Forget Remembered Sizes");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    for (UINT i = 0; i < ARRAYSIZE(g_toggles); ++i)
        AppendMenuW(menu, MF_STRING | (g_toggles[i]->on ? MF_CHECKED : 0), kToggleId + i, g_toggles[i]->title);
    AppendMenuW(menu, MF_STRING | (startsWithWindows() ? MF_CHECKED : 0), ID_STARTUP, L"Start With Windows");
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, ID_HIDE, L"Hide This Icon");
    AppendMenuW(menu, MF_STRING, ID_QUIT, L"Quit Movable Windows");

    POINT p;
    GetCursorPos(&p);
    const HWND target = g_lastWindow;
    SetForegroundWindow(g_main);
    const UINT id = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, p.x, p.y, 0, g_main, nullptr);
    DestroyMenu(menu);

    if (id == ID_FORGETALL) while (!g_learned.empty()) setLearned(g_learned.begin()->first, nullptr);
    else if (id == ID_STARTUP) toggleStartup();
    else if (id == ID_QUIT) DestroyWindow(g_main);
    else if (id == ID_HIDE) {
        if (MessageBoxW(nullptr, L"Movable Windows keeps running. To bring the icon back, open MovableWindows.exe again.",
                        L"Hide the icon?", MB_OKCANCEL | MB_ICONINFORMATION | MB_SETFOREGROUND) == IDOK) {
            g_hideIcon.on = true;
            saveToggle(g_hideIcon);
            trayIcon(NIM_DELETE);
        }
    }
    else if (id >= kForgetId) setLearned(Action(id - kForgetId), nullptr);
    else if (id >= kToggleId) { auto& t = *g_toggles[id - kToggleId]; t.on = !t.on; saveToggle(t); }
    else if (id >= kActionId) { apply(Action(id - kActionId), target); if (IsWindow(target)) SetForegroundWindow(target); }
}

// Windows' own edge snapping would fight with ours. It is switched off only while we run:
// nothing is written to the user's settings, and quitting puts it back.
BOOL g_nativeSnap;

LRESULT CALLBACK mainProc(HWND h, UINT m, WPARAM w, LPARAM l) {
    switch (m) {
    case WM_TRAY: if (l == WM_RBUTTONUP || l == WM_LBUTTONUP) showMenu(); return 0;
    case WM_ACTION: apply(Action(w), GetForegroundWindow()); return 0;
    case WM_GRAB: grabStart({short(LOWORD(l)), short(HIWORD(l))}, w != 0); return 0;
    case WM_GRABMOVE: grabMove(); return 0;
    case WM_GRABEND: grabEnd(); return 0;
    case WM_SHOWICON:
        g_hideIcon.on = false;
        saveToggle(g_hideIcon);
        trayIcon(NIM_ADD);
        return 0;
    case WM_TIMER:
        if (w == T_DRAG) dragTick();
        else if (w == T_SETTLE) settle();
        else if (w == T_TOAST) { KillTimer(h, T_TOAST); ShowWindow(g_toast, SW_HIDE); }
        return 0;
    case WM_SETTINGCHANGE:
        if (l && !wcscmp(reinterpret_cast<wchar_t*>(l), L"ImmersiveColorSet")) {
            HICON old = g_icon;
            g_icon = makeIcon();
            if (!g_hideIcon.on) trayIcon(NIM_MODIFY);
            DestroyIcon(old);
        }
        return 0;
    case WM_ENDSESSION: if (w) DestroyWindow(h); return 0;
    case WM_DESTROY:
        trayIcon(NIM_DELETE);
        if (g_nativeSnap) SystemParametersInfoW(SPI_SETWINARRANGING, TRUE, nullptr, 0);
        PostQuitMessage(0);
        return 0;
    }
    if (m == g_taskbarCreated && m) { if (!g_hideIcon.on) trayIcon(NIM_ADD); return 0; }
    return DefWindowProcW(h, m, w, l);
}

}  // namespace

int WINAPI wWinMain(HINSTANCE inst, HINSTANCE, PWSTR, int) {
    g_inst = inst;
    // Opening the app again brings a hidden icon back instead of starting a second copy.
    CreateMutexW(nullptr, FALSE, L"Local\\MovableWindows");
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        if (HWND other = FindWindowW(kClass, nullptr)) PostMessageW(other, WM_SHOWICON, 0, 0);
        return 0;
    }
    loadSettings();

    WNDCLASSW wc{};
    wc.hInstance = inst;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.lpfnWndProc = mainProc;
    wc.lpszClassName = kClass;
    RegisterClassW(&wc);
    wc.lpfnWndProc = overlayProc;
    wc.lpszClassName = kOverlay;
    RegisterClassW(&wc);
    g_taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    g_main = CreateWindowExW(WS_EX_TOOLWINDOW, kClass, L"Movable Windows", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, inst, nullptr);
    if (!g_main) return 1;
    g_preview = makeOverlay(110);
    g_toast = makeOverlay(235);
    g_icon = makeIcon();
    if (!g_hideIcon.on) trayIcon(NIM_ADD);

    SystemParametersInfoW(SPI_GETWINARRANGING, 0, &g_nativeSnap, 0);
    if (g_nativeSnap) SystemParametersInfoW(SPI_SETWINARRANGING, FALSE, nullptr, 0);

    const DWORD flags = WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS;
    SetWinEventHook(EVENT_SYSTEM_MOVESIZESTART, EVENT_SYSTEM_MOVESIZEEND, nullptr, onMoveSize, 0, 0, flags);
    SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, nullptr, onWindowEvent, 0, 0, flags);
    SetWinEventHook(EVENT_OBJECT_DESTROY, EVENT_OBJECT_DESTROY, nullptr, onWindowEvent, 0, 0, flags);

    HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    std::thread hooks(hookThread, ready);
    WaitForSingleObject(ready, INFINITE);
    CloseHandle(ready);

    MSG m;
    while (GetMessageW(&m, nullptr, 0, 0) > 0) {
        TranslateMessage(&m);
        DispatchMessageW(&m);
    }
    PostThreadMessageW(g_hookThread, WM_QUIT, 0, 0);
    hooks.join();
    return 0;
}
