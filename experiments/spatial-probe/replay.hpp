
#include <array>
#include <ctime>
extern "C" {
int moxi_replay_capture(const char *);
int moxi_replay_pixel(float, float, double *);
void moxi_replay_resize(float, float);
void moxi_replay_pointer(int, float, float, int, int);
void moxi_replay_scroll(float, float, float, float, int);
void moxi_replay_key(int, int);
void moxi_replay_resign_owner(uint64_t);
uintptr_t moxi_replay_image_identity(int);
}
static void mouse(App &app, int kind, Point point, int mods) {
  assert(moxi_window_select_instance(app.owner));
  moxi_replay_pointer(kind, point.x, point.y, mods, 1);
  app.events();
}
static void click(App &app, SPAction action) {
  Point p{70., 119. + action * 49};
  mouse(app, MOXI_EVENT_POINTER_DOWN, p, 0);
  mouse(app, MOXI_EVENT_POINTER_UP, p, 0);
  app.draw();
}
static void key(App &app, int key) {
  assert(moxi_window_select_instance(app.owner));
  moxi_replay_key(key, 0);
  app.events();
  app.draw();
}
static std::array<double, 3> pixel(double x, double y) {
  std::array<double, 3> rgb{};
  assert(moxi_replay_pixel(x, y, rgb.data()));
  return rgb;
}
static void capture(App &app, const std::filesystem::path &dir,
                    const std::string &name) {
  app.draw();
  assert(moxi_window_select_instance(app.owner));
  if (name == "04-clip-overlay" || name == "13-adapter-clip") {
    auto outside = pixel(230, 85),
         clipped =
             pixel(app.viewport.x + 80, app.viewport.y + app.viewport.h - 10);
    for (int i = 0; i < 3; i++)
      assert(std::abs(outside[i] - clipped[i]) < .001);
    auto overlay = pixel(app.viewport.x + 25, app.viewport.y + 30),
         scene = pixel(app.viewport.x + 250, app.viewport.y + 30);
    assert(std::abs(overlay[0] - scene[0]) > .03);
  }
  assert(moxi_replay_capture((dir / (name + ".png")).c_str()));
}
static int replay(const std::filesystem::path &directory) {
  std::filesystem::create_directories(directory);
  App app;
  app.open();
  app.draw();
  capture(app, directory, "01-perspective");
  size_t uploads = sp_uploads(app.renderer.get());
  mouse(app, MOXI_EVENT_POINTER_DOWN, point(430, 260), 0);
  mouse(app, MOXI_EVENT_DRAG_UPDATE, point(475, 285), 0);
  assert(app.dragging);
  capture(app, directory, "02-orbit-active");
  mouse(app, MOXI_EVENT_POINTER_UP, point(475, 285), 0);
  assert(sp_uploads(app.renderer.get()) == uploads);
  mouse(app, MOXI_EVENT_POINTER_DOWN, point(480, 300), MOXI_MOD_SHIFT);
  mouse(app, MOXI_EVENT_DRAG_UPDATE, point(505, 315), MOXI_MOD_SHIFT);
  mouse(app, MOXI_EVENT_POINTER_UP, point(505, 315), MOXI_MOD_SHIFT);
  assert(app.view.panX < 0 && app.view.panY > 0);
  float distance = app.view.distance;
  moxi_replay_scroll(500, 300, 0, -5, 0);
  app.events();
  assert(app.view.distance < distance);
  capture(app, directory, "02b-pan-dolly");
  click(app, SPActionCamera);
  assert(app.view.kind == SPCameraOrthographic);
  capture(app, directory, "03-orthographic");
  click(app, SPActionOverlay);
  click(app, SPActionScroll);
  assert(app.overlay && app.scroll == 72);
  capture(app, directory, "04-clip-overlay");
  // Overlay click resets instead of dragging the viewport.
  mouse(app, MOXI_EVENT_POINTER_DOWN, point(300, 130), 0);
  assert(!app.dragging);
  mouse(app, MOXI_EVENT_POINTER_UP, point(300, 130), 0);
  assert(app.view.kind == SPCameraPerspective);
  app.focus = SPFocusViewport;
  key(app, MOXI_KEY_TAB);
  assert(app.focus == SPFocusCamera);
  uint64_t cameraRev = app.revision.camera;
  key(app, MOXI_KEY_RIGHT);
  assert(app.revision.camera == cameraRev);
  capture(app, directory, "05-control-focus");
  moxi_replay_resize(680, 480);
  app.events();
  app.dirty = true;
  app.draw();
  assert(sp_width(app.frame.get()) ==
         lrint(app.viewport.w * moxi_window_scale_factor()));
  capture(app, directory, "06-resize");
  Handle stale = app.frame;
  std::weak_ptr<void> old = app.renderer;
  click(app, SPActionDispose);
  assert(app.disposed && !app.frame && !app.renderer && old.expired());
  assert(!app.accept(stale));
  capture(app, directory, "07-disposed");
  click(app, SPActionDispose);
  assert(!app.disposed && app.frame && !app.accept(stale));
  capture(app, directory, "08-recreated");
  // F02 isolation: callback/draw of A while B is selected; same resource id.

  App other;
  other.open();
  other.draw();
  auto otherImage = moxi_replay_image_identity(SPImageResource);
  assert(otherImage);
  mouse(app, MOXI_EVENT_POINTER_DOWN, point(500, 230), 0);
  assert(moxi_window_select_instance(other.owner));
  moxi_replay_resign_owner(app.owner);
  app.events();
  assert(!app.dragging);
  key(app, MOXI_KEY_ESCAPE);
  assert(!app.dragging);
  assert(moxi_window_select_instance(other.owner));
  assert(moxi_replay_image_identity(SPImageResource) == otherImage);
  other.close();
  assert(moxi_window_select_instance(app.owner));
  app.focus = SPFocusViewport;
  key(app, MOXI_KEY_RIGHT);
  capture(app, directory, "09-focus-recovery");
  moxi_replay_resize(900, 620);
  app.events();
  app.dirty = true;
  app.draw();
  click(app, SPActionReset);
  if (app.scroll)
    click(app, SPActionScroll);
  if (app.overlay)
    click(app, SPActionOverlay);
  capture(app, directory, "10-bridge-comparison");
#if SP_SCENEKIT
  click(app, SPActionRenderer);
  assert(app.backend == SPBackendSceneKit);
  capture(app, directory, "11-adapter-perspective");
  click(app, SPActionCamera);
  capture(app, directory, "12-adapter-orthographic");
  click(app, SPActionOverlay);
  click(app, SPActionScroll);
  capture(app, directory, "13-adapter-clip");
  click(app, SPActionDispose);
  click(app, SPActionDispose);
  capture(app, directory, "14-adapter-recreated");
#endif

  for (int i = 0; i < (SP_SCENEKIT ? 2 : 1); ++i) {
    auto initial = sp_submissions(app.renderer.get());
    double start = seconds();
    auto cpu = std::clock();
    while (seconds() - start < .3) {
      moxi_window_wait(std::max(0., .3 - (seconds() - start)));
      app.events();
      app.draw();
    }
    assert(sp_submissions(app.renderer.get()) == initial);
    std::printf("IDLE\t%s\t%.9f\t%.9f\n", backendName(app.backend),
                seconds() - start,
                1000. * (std::clock() - cpu) / CLOCKS_PER_SEC);
    if (SP_SCENEKIT && i == 0) {
      app.action(SPActionRenderer);
      app.draw();
    }
  }
  std::printf("HOST\t%.9f\t%s\n", app.publishMS, sp_device(app.renderer.get()));
  app.close();
  return 0;
}
