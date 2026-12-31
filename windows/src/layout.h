// The placement rules of Movable Windows, ported from WindowAction.swift, WindowManager.swift
// and DragSnapper.swift. Plain arithmetic with no Windows calls, so tests/layout_tests.cpp can check it.
#pragma once
#include <algorithm>
#include <cmath>
#include <optional>
#include <vector>

namespace mw {

struct Rect {
    double x = 0, y = 0, w = 0, h = 0;
    double right() const { return x + w; }
    double bottom() const { return y + h; }
    bool contains(double px, double py) const { return px >= x && px < right() && py >= y && py < bottom(); }
    Rect inset(double d) const { return {x + d, y + d, w - 2 * d, h - 2 * d}; }
    Rect intersect(const Rect& o) const {
        double l = std::max(x, o.x), t = std::max(y, o.y);
        double r = std::min(right(), o.right()), b = std::min(bottom(), o.bottom());
        return r > l && b > t ? Rect{l, t, r - l, b - t} : Rect{};
    }
    bool empty() const { return w <= 0 || h <= 0; }
};

inline bool closeTo(const Rect& a, const Rect& b, double tolerance = 3) {
    return std::abs(a.x - b.x) < tolerance && std::abs(a.y - b.y) < tolerance &&
           std::abs(a.w - b.w) < tolerance && std::abs(a.h - b.h) < tolerance;
}

// Same numbers as the Mac app (and Rectangle).
enum class Action {
    None = -1,
    LeftHalf = 0, RightHalf = 1, Maximize = 2, MaximizeHeight = 3,
    PreviousDisplay = 4, NextDisplay = 5,
    Larger = 8, Smaller = 9,
    BottomHalf = 10, TopHalf = 11, Center = 12,
    BottomLeft = 13, BottomRight = 14, TopLeft = 15, TopRight = 16,
    Restore = 19,
    FirstThird = 20, FirstTwoThirds = 21, CenterThird = 22, LastTwoThirds = 23, LastThird = 24,
    TopCenterLeftEighth = 59, TopRightEighth = 61,
    CenterTwoThirds = 84,
};

struct ActionInfo {
    Action action;
    const wchar_t* title;
    const wchar_t* keys;             // shown in the menu, after "Right Ctrl + Right Alt"
    std::optional<Rect> fraction;    // default place inside the usable area; empty if it depends on the window
};

inline const std::vector<ActionInfo>& actions() {
    constexpr double t = 1.0 / 3.0;
    static const std::vector<ActionInfo> all = {
        {Action::LeftHalf, L"Left Half", L"\u2190", Rect{0, 0, .5, 1}},
        {Action::RightHalf, L"Right Half", L"\u2192", Rect{.5, 0, .5, 1}},
        {Action::TopHalf, L"Top Half", L"\u2191", Rect{0, 0, 1, .5}},
        {Action::BottomHalf, L"Bottom Half", L"\u2193", Rect{0, .5, 1, .5}},
        {Action::TopLeft, L"Top Left", L"U", Rect{0, 0, .5, .5}},
        {Action::TopRight, L"Top Right", L"I", Rect{.5, 0, .5, .5}},
        {Action::BottomLeft, L"Bottom Left", L"J", Rect{0, .5, .5, .5}},
        {Action::BottomRight, L"Bottom Right", L"K", Rect{.5, .5, .5, .5}},
        {Action::FirstThird, L"First Third", L"D", Rect{0, 0, t, 1}},
        {Action::CenterThird, L"Center Third", L"F", Rect{t, 0, t, 1}},
        {Action::LastThird, L"Last Third", L"G", Rect{2 * t, 0, t, 1}},
        {Action::FirstTwoThirds, L"First Two Thirds", L"E", Rect{0, 0, 2 * t, 1}},
        {Action::CenterTwoThirds, L"Center Two Thirds", L"R", Rect{t / 2, 0, 2 * t, 1}},
        {Action::LastTwoThirds, L"Last Two Thirds", L"T", Rect{t, 0, 2 * t, 1}},
        {Action::Maximize, L"Maximize", L"Enter", Rect{0, 0, 1, 1}},
        {Action::MaximizeHeight, L"Maximize Height", L"Shift + \u2191", {}},
        {Action::Larger, L"Make Larger", L"=", {}},
        {Action::Smaller, L"Make Smaller", L"\u2212", {}},
        {Action::Center, L"Center", L"C", {}},
        {Action::Restore, L"Restore", L"Backspace", {}},
        {Action::NextDisplay, L"Next Display", L"Shift + \u2192", {}},
        {Action::PreviousDisplay, L"Previous Display", L"Shift + \u2190", {}},
        {Action::TopCenterLeftEighth, L"Top Center Left Eighth", L"", Rect{.25, 0, .25, .5}},
        {Action::TopRightEighth, L"Top Right Eighth", L"", Rect{.75, 0, .25, .5}},
    };
    return all;
}

inline const ActionInfo* info(Action a) {
    for (auto& i : actions()) if (i.action == a) return &i;
    return nullptr;
}

/// Actions that put a window in a fixed place. These can remember a custom size.
inline bool isPositional(Action a) { auto i = info(a); return i && i->fraction.has_value(); }

/// A fraction of the usable area, in whole pixels. Edges are rounded, so neighbours always meet.
inline Rect place(const Rect& f, const Rect& usable) {
    double l = std::round(usable.x + f.x * usable.w), t = std::round(usable.y + f.y * usable.h);
    double r = std::round(usable.x + f.right() * usable.w), b = std::round(usable.y + f.bottom() * usable.h);
    return {l, t, r - l, b - t};
}

/// Target for the actions that start from the window's current frame.
inline std::optional<Rect> relative(Action a, const Rect& cur, const Rect& u, double scale) {
    switch (a) {
    case Action::MaximizeHeight: return Rect{cur.x, u.y, cur.w, u.h};
    case Action::Center:
        return Rect{std::round(u.x + (u.w - cur.w) / 2), std::round(u.y + (u.h - cur.h) / 2), cur.w, cur.h};
    case Action::Larger:
    case Action::Smaller: {
        Rect r = cur.inset((a == Action::Larger ? -30 : 30) * scale);
        if (r.w < 200 * scale || r.h < 120 * scale) return cur;
        r = r.intersect(u);
        return r.empty() ? cur : r;
    }
    default: return std::nullopt;
    }
}

/// Same relative spot on another display, kept fully on screen.
inline Rect toDisplay(const Rect& cur, const Rect& from, const Rect& to) {
    double w = std::min(cur.w, to.w), h = std::min(cur.h, to.h);
    double x = to.x + (cur.x - from.x) / from.w * to.w, y = to.y + (cur.y - from.y) / from.h * to.h;
    return {std::round(std::clamp(x, to.x, to.right() - w)), std::round(std::clamp(y, to.y, to.bottom() - h)), w, h};
}

/// Where a window should slide to when its minimum size makes it spill out of the usable area.
inline Rect keepInside(Rect f, const Rect& u) {
    if (f.right() > u.right() + 1) f.x = std::max(u.x, u.right() - f.w);
    if (f.x < u.x - 1) f.x = u.x;
    if (f.bottom() > u.bottom() + 1) f.y = std::max(u.y, u.bottom() - f.h);
    if (f.y < u.y - 1) f.y = u.y;
    return f;
}

/// Which action a drop at (x, y) triggers on a display. `prior` is what the drag was showing:
/// on the bottom edge, sliding from a side third into the middle gives two thirds.
inline Action snapTarget(double x, double y, const Rect& d, double scale, Action prior) {
    const double margin = 5 * scale, corner = 20 * scale, shortEdge = 145 * scale;
    const bool left = x <= d.x + margin, right = x >= d.right() - margin - 1;
    const bool top = y <= d.y + margin, bottom = y >= d.bottom() - margin - 1;
    const bool cl = x <= d.x + corner, cr = x >= d.right() - corner;
    const bool ct = y <= d.y + corner, cb = y >= d.bottom() - corner;

    if ((left && ct) || (top && cl)) return Action::TopCenterLeftEighth;
    if ((right && ct) || (top && cr)) return Action::TopRightEighth;
    if ((left && cb) || (bottom && cl)) return Action::BottomLeft;
    if ((right && cb) || (bottom && cr)) return Action::BottomRight;
    if (top) return Action::Maximize;
    if (bottom) {
        const double third = std::floor(d.w / 3);
        if (x <= d.x + third) return Action::FirstThird;
        if (x >= d.right() - third) return Action::LastThird;
        if (prior == Action::FirstThird || prior == Action::FirstTwoThirds) return Action::FirstTwoThirds;
        if (prior == Action::LastThird || prior == Action::LastTwoThirds) return Action::LastTwoThirds;
        return Action::CenterThird;
    }
    if (left) {
        if (y <= d.y + shortEdge) return Action::TopHalf;
        if (y >= d.bottom() - shortEdge) return Action::BottomHalf;
        return Action::LeftHalf;
    }
    if (right) return Action::LastTwoThirds;
    return Action::None;
}

}  // namespace mw
