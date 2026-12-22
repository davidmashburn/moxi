#include "../../native/linux_window.h"
#include "../../native/moxi_window_events.h"
#include "fixture.hpp"
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <format>
#include <memory>
#include <stdexcept>
#include <string>
#include <unistd.h>
extern "C" {
uint64_t moxi_window_create_instance();
int moxi_window_select_instance(uint64_t);
int moxi_window_destroy_instance(uint64_t);
}
using Handle = std::shared_ptr<void>;
static double seconds() {
  return std::chrono::duration<double>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}
static bool equal(SPRevision a, SPRevision b) {
  return a.scene == b.scene && a.camera == b.camera &&
         a.geometry == b.geometry && a.viewport == b.viewport &&
         a.generation == b.generation;
}
struct Box {
  double x, y, w, h;
};
struct Point {
  double x, y;
};
static Box box(double x, double y, double w, double h) { return {x, y, w, h}; }
static Point point(double x, double y) { return {x, y}; }
static bool inside(Point p, Box r) {
  return p.x >= r.x && p.x < r.x + r.w && p.y >= r.y && p.y < r.y + r.h;
}
enum SPAction {
  SPActionCamera,
  SPActionRenderer,
  SPActionOverlay,
  SPActionScroll,
  SPActionReset,
  SPActionDispose,
  SPActionCount
};
enum SPFocus {
  SPFocusCamera,
  SPFocusRenderer,
  SPFocusOverlay,
  SPFocusScroll,
  SPFocusReset,
  SPFocusDispose,
  SPFocusViewport,
  SPFocusCount
};
static const int SPImageResource = 7301;
static const char *backendName(SPBackend backend) {
  return backend == SPBackendBridge ? "Metal bridge extension"
                                    : "SceneKit adapter";
}
struct App {
  uint64_t owner = 0;
  Handle renderer, frame;
  SPView view = defaultView();
  SPRevision revision{1, 1, 1, 1, 1};
  SPBackend backend = SPBackendBridge;
  Box viewport{};
  double scroll = 0;
  SPFocus focus = SPFocusViewport;
  SPAction armed = SPActionCount;
  bool overlayArmed = false, overlay = false, dragging = false, dirty = true,
       disposed = false;
  Point pointer{};
  std::string message = "Drag to orbit; Shift-drag to pan; wheel to dolly.";
  double publishMS = 0;
  void selectWindow() const {
    if (!owner || !moxi_window_select_instance(owner))
      throw std::runtime_error("Spatial window is unavailable");
  }
  void createRenderer() {
    renderer = Handle(sp_renderer_create(backend), sp_release);
    if (!renderer || !uploadFixture(renderer.get(), 2, 1, false))
      throw std::runtime_error("Could not initialize the spatial renderer");
  }
  void open() {
    owner = moxi_window_create_instance();
    selectWindow();
    moxi_window_open("Moxi spatial-probe / D05 S0", 900, 620, 620, 440, 1200,
                     900, 1, 0);
    moxi_window_set_surface(.045, .065, .095, 1);
    createRenderer();
    while (moxi_window_poll_event()) {
    }
  }
  bool accept(const Handle &frame) {
    if (disposed || !frame || !equal(sp_revision(frame.get()), revision))
      return false;
    this->frame = frame;
    return true;
  }
  void draw() {
    if (!dirty)
      return;
    selectWindow();
    double begin = seconds();
    double width = moxi_window_width(), height = moxi_window_height();
    Box next = box(242, 96, width - 266, height - 182);
    if (!(next.w == viewport.w && next.h == viewport.h))
      revision.viewport++;
    viewport = next;
    if (!disposed && (!frame || !equal(sp_revision(frame.get()), revision))) {
      double scale = moxi_window_scale_factor();
      Handle nextFrame(sp_render(renderer.get(), lrint(next.w * scale),
                                 lrint(next.h * scale), view, revision),
                       sp_release);
      if (!accept(nextFrame)) {
        frame = nullptr;
        message = "Frame unavailable (capacity or stale revision).";
      }
    }
    sp_present(frame.get(), SPImageResource, next.w, next.h);
    moxi_window_begin_frame();
    moxi_window_set_label_at(0, "SPATIAL PROBE   /   D05 S0", 24, 20,
                             width - 48, 32, .94, .96, 1, 1, 23, 0);
    auto subtitle = std::format(
        "{}  |  {}  |  {} triangles", backendName(backend),
        view.kind == SPCameraPerspective ? "Perspective 45°" : "Orthographic",
        sp_vertices(renderer.get()) / 3);
    moxi_window_set_label_at(1, subtitle.c_str(), 24, 57, width - 48, 24, .56,
                             .76, .94, 1, 15, 0);
    const char *titles[] = {
        view.kind == SPCameraPerspective ? "Use orthographic"
                                         : "Use perspective",
        "Switch renderer",
        overlay ? "Hide overlay" : "Show overlay",
        scroll ? "Restore scroll" : "Scroll / clip 72px",
        "Reset camera",
        disposed ? "Recreate resources" : "Dispose resources"};
    for (int i = 0; i < SPActionCount; i++)
      moxi_window_set_button_at(i, titles[i], 24, 100 + i * 49, 194, 38, .12,
                                .19, .28, 1, .94, .97, 1, 1, 6, 14, 0,
                                focus == i, 0, 0, 1);
    moxi_window_set_label_at(
        2,
        height < 550 ? "Tab / Enter: controls\nArrows: orbit • +/-: "
                       "zoom\nShift-drag: pan"
                     : "Tab: change focus\nEnter: activate\nArrows: orbit\n+ / "
                       "-: dolly\nEsc: end drag\n\nCamera frames retain mesh.",
        24, 404, 200, height - 414, .66, .75, .85, 1, 13, 1);
    moxi_window_set_clip(1, next.x, next.y, next.w, next.h);
    moxi_window_set_image_at(
        0, SPImageResource,
        (disposed ? "Resources disposed — recreate" : "No current frame"),
        next.x, next.y - scroll, next.w, next.h, .12, .16, .22, 1, .9, .9, .95,
        1, 0);
    if (overlay) {
      // Ordinary host button overlays the scene and wins input routing.
      moxi_window_set_button_at(SPActionCount, "Overlay • reset camera",
                                next.x + 16, next.y + 16, 220, 38, .2, .17, .35,
                                1, 1, 1, 1, 1, 5, 14, 0, 0, 0, 0, 1);
    }
    if (disposed)
      moxi_window_set_label_at(4, "Viewport resources released", next.x + 20,
                               next.y + 90, next.w - 40, 30, .85, .9, 1, 1, 15,
                               0);
    moxi_window_set_clip(0, 0, 0, 0, 0);
    if (focus == SPFocusViewport) {
      moxi_window_begin_custom_paint();
      moxi_window_add_custom_rect(next.x - 2, next.y - 2, next.w + 4,
                                  next.h + 4, 0, 0, 0, 0, .4, .75, 1, 1, 2);
    }
    auto status =
        std::format("{}\nframe s{} c{} g{} v{} / generation {} · {}", message,
                    revision.scene, revision.camera, revision.geometry,
                    revision.viewport, revision.generation,
                    disposed ? "DISPOSED" : (frame ? "ready" : "unavailable"));
    moxi_window_set_label_at(3, status.c_str(), 242, height - 75, width - 265,
                             60, .76, .84, .92, 1, 12, 1);
    moxi_window_end_frame();
    publishMS = (seconds() - begin) * 1000;
    dirty = false;
  }
  void action(SPAction action) {
    switch (action) {
    case SPActionCamera:
      view.kind = view.kind == SPCameraPerspective ? SPCameraOrthographic
                                                   : SPCameraPerspective;
      revision.camera++;
      break;
    case SPActionRenderer: {
#if SP_SCENEKIT
      backend =
          backend == SPBackendBridge ? SPBackendSceneKit : SPBackendBridge;
      renderer = nullptr;
      frame = nullptr;
      revision.generation++;
      disposed = false;
      createRenderer();
#else
      message = "SceneKit excluded from this bridge-only build.";
#endif
      break;
    }
    case SPActionOverlay:
      overlay = !overlay;
      break;
    case SPActionScroll:
      scroll = scroll ? 0 : 72;
      break;
    case SPActionReset:
      view = defaultView();
      revision.camera++;
      break;
    case SPActionDispose:
      revision.generation++;
      frame = nullptr;
      renderer = nullptr;
      dragging = false;
      disposed = !disposed;
      if (!disposed) {
        createRenderer();
      }
      break;
    case SPActionCount:
      return;
    }
    dirty = true;
  }
  void events() {
    selectWindow();
    int event;
    while ((event = moxi_window_poll_event()) != MOXI_EVENT_NONE) {
      Point p = point(moxi_window_event_x(), moxi_window_event_y());
      int key = moxi_window_event_key();
      if (event == MOXI_EVENT_WINDOW_RESIZED) {
        dirty = true;
        dragging = false;
      } else if (event == MOXI_EVENT_POINTER_CANCEL) {
        armed = SPActionCount;
        overlayArmed = false;
        dragging = false;
        message = "Camera capture cancelled; view retained.";
        dirty = true;
      } else if (event == MOXI_EVENT_POINTER_DOWN) {
        dragging = false;
        pointer = p;
        armed = SPActionCount;
        overlayArmed = false;
        for (int i = 0; i < SPActionCount; i++)
          if (inside(p, box(24, 100 + i * 49, 194, 38))) {
            focus = (SPFocus)i;
            armed = (SPAction)i;
            dirty = true;
          }
        if (inside(p, viewport)) {
          focus = SPFocusViewport;
          dirty = true;
          bool overOverlay =
              overlay &&
              inside(p, box(viewport.x + 16, viewport.y + 16, 220, 38));
          overlayArmed = overOverlay;
          dragging = !disposed && !overOverlay;
        }
      } else if (event == MOXI_EVENT_POINTER_UP) {
        dragging = false;
        if (overlayArmed &&
            inside(p, box(viewport.x + 16, viewport.y + 16, 220, 38)))
          this->action(SPActionReset);
        else if (armed < SPActionCount &&
                 inside(p, box(24, 100 + armed * 49, 194, 38)))
          this->action(armed);
        armed = SPActionCount;
        overlayArmed = false;
      } else if (event == MOXI_EVENT_DROP) {
        dragging = false;
        armed = SPActionCount;
        overlayArmed = false;
      } else if (event == MOXI_EVENT_DRAG_UPDATE && dragging) {
        float dx = p.x - pointer.x, dy = p.y - pointer.y;
        if (moxi_window_event_modifiers() & MOXI_MOD_SHIFT) {
          view.panX -= dx * .006;
          view.panY += dy * .006;
        } else {
          view.yaw += dx * .008;
          view.pitch = fmaxf(-1.4, fminf(1.4, view.pitch + dy * .008));
        }
        pointer = p;
        revision.camera++;
        dirty = true;
      } else if (event == MOXI_EVENT_SCROLL && inside(p, viewport)) {
        if (moxi_window_event_modifiers() & MOXI_MOD_SHIFT)
          scroll = fmax(0, fmin(120, scroll + moxi_window_event_scroll_y()));
        else if (!disposed) {
          view.distance = fmaxf(
              2, fminf(40, view.distance + moxi_window_event_scroll_y() * .04));
          revision.camera++;
        }
        dirty = true;
      } else if (event == MOXI_EVENT_KEY_DOWN) {
        if (key == MOXI_KEY_TAB) {
          focus = (SPFocus)((focus +
                             ((moxi_window_event_modifiers() & MOXI_MOD_SHIFT)
                                  ? SPFocusCount - 1
                                  : 1)) %
                            SPFocusCount);
          dragging = false;
          dirty = true;
        } else if (key == MOXI_KEY_ENTER && focus < SPFocusViewport)
          this->action((SPAction)focus);
        else if (key == MOXI_KEY_ESCAPE) {
          dragging = false;
          message = "Camera capture cancelled; view retained.";
          dirty = true;
        } else if (focus == SPFocusViewport && !disposed) {
          bool changed = true;
          if (key == MOXI_KEY_LEFT)
            view.yaw -= .12;
          else if (key == MOXI_KEY_RIGHT)
            view.yaw += .12;
          else if (key == MOXI_KEY_UP)
            view.pitch = fminf(1.4, view.pitch + .12);
          else if (key == MOXI_KEY_DOWN)
            view.pitch = fmaxf(-1.4, view.pitch - .12);
          else if (key == '+' || key == '=')
            view.distance = fmaxf(2, view.distance - .25);
          else if (key == '-')
            view.distance = fminf(40, view.distance + .25);
          else
            changed = false;
          if (changed) {
            revision.camera++;
            dirty = true;
          }
        }
      }
    }
  }
  void close() {
    renderer = nullptr;
    frame = nullptr;
    if (!moxi_window_destroy_instance(owner))
      throw std::runtime_error("Could not release the spatial window");
    owner = 0;
  }
};
#ifdef SP_REPLAY
#include "replay.hpp"
#endif
int main(int argc, char **argv) try {
  if (argc == 3 && !strcmp(argv[1], "--replay")) {
#ifdef SP_REPLAY
    return replay(argv[2]);
#else
    auto executable = std::filesystem::canonical(argv[0]);
    auto driver = executable.parent_path().parent_path().parent_path() /
                  "experiments/spatial-probe/verify.py";
    execlp("python3", "python3", driver.c_str(), executable.c_str(), argv[2],
           (char *)nullptr);
    std::perror("Launch the spatial verification driver");
    return 1;
#endif
  }
  if (argc != 1) {
    std::fprintf(stderr, "Usage: spatial-probe [--replay capture-directory]\n");
    return 2;
  }
  App app;
  app.open();
  while (moxi_window_is_open()) {
    app.events();
    app.draw();
    moxi_window_wait(-1);
  }
  app.close();
} catch (const std::exception &error) {
  std::fprintf(stderr, "%s\n", error.what());
  return 1;
}
