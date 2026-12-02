# Movable Windows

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
