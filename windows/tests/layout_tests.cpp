#include "../src/layout.h"
#include <cstdio>
using namespace mw;

static int failures = 0;
#define CHECK(x) do { if (!(x)) { ++failures; std::printf("FAILED line %d: %s\n", __LINE__, #x); } } while (0)

int main() {
    const Rect d{0, 0, 2560, 1440}, u{0, 0, 2560, 1392}, side{-1024, 513, 1024, 768};
    auto frac = [&](Action a) { return place(*info(a)->fraction, u); };
    auto snap = [&](double x, double y, Action prior = Action::None) { return snapTarget(x, y, d, 1, prior); };

    // halves and thirds meet exactly and fill the area
    CHECK(closeTo(frac(Action::LeftHalf), {0, 0, 1280, 1392}, .5));
    CHECK(frac(Action::LeftHalf).right() == frac(Action::RightHalf).x);
    CHECK(frac(Action::FirstThird).right() == frac(Action::CenterThird).x);
    CHECK(frac(Action::CenterThird).right() == frac(Action::LastThird).x);
    CHECK(frac(Action::LastThird).right() == 2560);
    CHECK(place(*info(Action::RightHalf)->fraction, side).right() == 0);

    // edges and corners
    CHECK(snap(1280, 0) == Action::Maximize);
    CHECK(snap(0, 0) == Action::TopCenterLeftEighth);
    CHECK(snap(2559, 0) == Action::TopRightEighth);
    CHECK(snap(0, 1439) == Action::BottomLeft);
    CHECK(snap(2559, 1439) == Action::BottomRight);
    CHECK(snap(0, 700) == Action::LeftHalf);
    CHECK(snap(0, 100) == Action::TopHalf);
    CHECK(snap(0, 1350) == Action::BottomHalf);
    CHECK(snap(2559, 700) == Action::LastTwoThirds);
    CHECK(snap(1280, 700) == Action::None);

    // bottom edge: thirds, and two thirds when sliding inward
    CHECK(snap(300, 1439) == Action::FirstThird);
    CHECK(snap(2300, 1439) == Action::LastThird);
    CHECK(snap(1280, 1439) == Action::CenterThird);
    CHECK(snap(1280, 1439, Action::FirstThird) == Action::FirstTwoThirds);
    CHECK(snap(1280, 1439, Action::LastThird) == Action::LastTwoThirds);

    // a display with negative coordinates
    CHECK(snapTarget(-1024, 900, side, 1, Action::None) == Action::LeftHalf);
    CHECK(snapTarget(-500, 513, side, 1, Action::None) == Action::Maximize);

    // window-relative actions
    const Rect w{100, 100, 900, 600};
    CHECK(closeTo(*relative(Action::Center, w, u, 1), {830, 396, 900, 600}, .5));
    CHECK(closeTo(*relative(Action::MaximizeHeight, w, u, 1), {100, 0, 900, 1392}, .5));
    CHECK(closeTo(*relative(Action::Larger, w, u, 1), {70, 70, 960, 660}, .5));
    CHECK(closeTo(*relative(Action::Smaller, {0, 0, 210, 130}, u, 1), {0, 0, 210, 130}, .5));

    // other displays, and windows too big for their spot
    const Rect moved = toDisplay({2000, 1000, 1200, 900}, u, side);
    CHECK(moved.x >= side.x && moved.right() <= side.right() && moved.y >= side.y && moved.bottom() <= side.bottom());
    CHECK(closeTo(keepInside({1707, 0, 1000, 1392}, u), {1560, 0, 1000, 1392}, .5));

    if (failures) { std::printf("%d failed\n", failures); return 1; }
    std::printf("all layout tests passed\n");
}
