# Movable Windows

There is a version for [macOS](#what-it-does) and one for [Windows](#windows-version).

A small macOS menu-bar window manager: Rectangle's default keyboard shortcuts, plus free placement that works with Stage Manager and sizes it learns from your mouse.

## What it does

**Keyboard shortcuts (Rectangle's keys, on RIGHT ⌘ + RIGHT ⌥)**

Hold the **right** Command and **right** Option keys together (R⌘⌥) and press the key. The left-hand ⌘ and ⌥ keep their normal jobs (app shortcuts, word jumps, special characters).

| Action | Shortcut |
|---|---|
| Left / Right / Top / Bottom half | R⌘⌥ ← → ↑ ↓ |
| Top left / Top right / Bottom left / Bottom right | R⌘⌥ U / I / J / K |
| First / Center / Last third | R⌘⌥ D / F / G |
| First / Center / Last two thirds | R⌘⌥ E / R / T |
| Maximize | R⌘⌥ ↩ |
| Maximize height | R⌘⌥⇧ ↑ |
| Make larger / smaller | R⌘⌥ = / − |
| Center | R⌘⌥ C |
| Restore | R⌘⌥ ⌫ |
| Next / Previous display | R⌘⌥⇧ → / ← |

Pressing Left/Right Half again when the window is already there moves it to the next display.

**Mouse**

- **Place anywhere:** drag a window and drop it anywhere. It stays exactly where you drop it.
- **Snap at the edges:** drop a window at a screen edge or corner to snap it. A preview shows where it will go.
  - Top edge: maximize. Left edge: left half (top/bottom half near the corners). Right edge: last two thirds.
  - Bottom edge: thirds (slide from a side third into the middle for two thirds). Bottom corners: quarters.
  - Top-left corner: top center-left eighth. Top-right corner: top right eighth.
- **Remembers your sizes:** snap a window somewhere, then resize it with the mouse. The next time you snap a window there, by shortcut or by dragging, it uses your size. Use **Forget Remembered Sizes** in the menu to go back to the default.
- **Unsnap:** drag a snapped window away and it goes back to the size it had before.
- **⌃⌘ + drag** anywhere in a window to move it. **⌃⌥⌘ + drag** to resize it from the nearest corner.

**Stage Manager:** when Stage Manager is on, snapping leaves room for the strip of recent apps. You can turn this off in the menu.

## Build & install

```bash
./build.sh --install
```

This needs Xcode or the Command Line Tools and macOS 13 or later. The first time you run it, allow **Movable Windows** in System Settings → Privacy & Security → Accessibility.

## Windows version

The Windows app is in [`windows/`](windows). It is written separately in C++ and follows the same rules: the same snap areas, the same letters, and sizes it learns from your mouse. It lives in the notification area next to the clock.

**[Download MovableWindows.exe](https://github.com/pchoke99-afk/movable-windows-/releases/latest/download/MovableWindows.exe)** and open it. There is nothing to install. The app is not signed, so Windows may warn you before opening it, or block it if Smart App Control is on.

**Keyboard shortcuts**

Hold **Right Shift + Right Ctrl** and press an arrow key for the halves. Everything is also on **Right Ctrl + Right Alt**:

| Action | Shortcut |
|---|---|
| Left / Right / Top / Bottom half | Right Shift + Right Ctrl + ← → ↑ ↓, or Right Ctrl + Right Alt + ← → ↑ ↓ |
| Top left / Top right / Bottom left / Bottom right | Right Ctrl + Right Alt + U / I / J / K |
| First / Center / Last third | Right Ctrl + Right Alt + D / F / G |
| First / Center / Last two thirds | Right Ctrl + Right Alt + E / R / T |
| Maximize | Right Ctrl + Right Alt + Enter |
| Maximize height | Right Ctrl + Right Alt + Shift + ↑ |
| Make larger / smaller | Right Ctrl + Right Alt + = / − |
| Center | Right Ctrl + Right Alt + C |
| Restore | Right Ctrl + Right Alt + Backspace |
| Next / Previous display | Right Ctrl + Right Alt + Shift + → / ← |

Pressing Left/Right Half again moves the window to the next display. If your keyboard has a **Menu** key where Right Ctrl should be, it counts as Right Ctrl; pressed alone it still opens the right-click menu.

**Mouse**

- Drop a window at a screen edge or corner to snap it. The areas are the same as on the Mac.
- Drag a snapped window away and it gets its old size back when you let go.
- Resize a snapped window and that size is remembered for that spot.
- **Ctrl + Win + drag** anywhere in a window to move it. **Ctrl + Alt + Win + drag** to resize it from the nearest corner.

**Good to know**

- Windows' own edge snapping is off while the app runs and comes back when you quit it.
- Shortcuts are left alone while a full-screen game or video is in front.
- Windows does not let a normal app move windows that run as administrator.
- It does not start with Windows until you tick **Start With Windows** in its menu.

**Build**

You need Visual Studio, or its Build Tools, with "Desktop development with C++".

```bat
windows\build.cmd
```

This runs the layout tests and creates `windows\build\MovableWindows.exe`.
