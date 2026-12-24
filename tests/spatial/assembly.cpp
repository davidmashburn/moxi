#include "../../native/spatial/core.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <limits>
using namespace moxi::spatial;
static int checks;
#define CHECK(x) do { ++checks; if (!(x)) { fprintf(stderr,"line %d: %s\n",__LINE__,#x); abort(); } } while(0)
static bool near(double a,double b) { return fabs(a-b)<1e-7; }
static std::vector<Object> fixture() {
  // Deliberately child-before-parent, nonconsecutive IDs.
  return {{72,{{1,0,0},0,.5},{.2,.7,1},10},
          {10,{{0,0,0},pi/2,1.5},{1,.3,.1}},
          {405,{{0,1,0},0,.5},{.3,1,.4},72}};
}
static void checkScaleBoundary(Session &s, uint64_t leaf) {
  // .19 * .53 * factor reaches .1, but converting to local and back
  // produces the double just below .1. Twice the scale behaves likewise.
  constexpr double factor = .9930486593843098;
  CHECK(s.select(2));
  auto before = s.document();
  auto history = s.undoCount();
  auto vertices = s.frame().vertices.size();
  auto original = s.worldTransform(2)->scale;
  auto adjacent = std::nextafter(factor, 1.);
  CHECK(s.operation({Tool::Scale, adjacent}));
  CHECK(s.worldTransform(2)->scale == original * adjacent);
  CHECK(valid(*s.worldTransform(leaf)) && s.frame().vertices.size() == vertices);
  CHECK(s.undo() && s.document() == before);
  auto revision = s.revision();
  CHECK(!s.operation({Tool::Scale, factor}));
  CHECK(!s.gesture() && s.selection() == 2 && s.revision() == revision);
  CHECK(s.document() == before && s.undoCount() == history && s.redoCount() == 1);
  CHECK(s.redo() && s.worldTransform(2)->scale == original * adjacent);
  CHECK(s.undo() && s.document() == before);

  auto p = project({.6,.6,0}, s.camera(), s.viewport());
  CHECK(s.pointerDown(Tool::Scale, p.x, p.y) == Route::Manipulation);
  CHECK(s.pointerMove(p.x + 4, p.y - 4, false));
  // This valid request also rounds on storage. Preview the actual result.
  constexpr double nearby = .9930486593843102;
  CHECK(s.preview({Tool::Scale, nearby}));
  auto local = *s.localTransform(2);
  CHECK(local.scale == original * nearby / .19);
  CHECK(s.worldTransform(2)->scale == .19 * local.scale);
  CHECK(s.worldTransform(2, false)->scale == original);
  auto world = *s.worldTransform(leaf);
  CHECK(valid(local) && valid(world) && s.frame().vertices.size() == vertices);
  revision = s.revision();
  CHECK(!s.preview({Tool::Scale, factor}));
  CHECK(s.gesture() && s.selection() == 2 && s.revision() == revision);
  CHECK(s.document() == before && s.undoCount() == history && s.redoCount() == 1);
  CHECK(s.localTransform(2) == local && s.worldTransform(leaf) == world);
  CHECK(s.pointerUp() && s.undoCount() == history + 1 && !s.redoCount());
  CHECK(s.document().objects[1].transform == local && s.worldTransform(leaf) == world);
  CHECK(s.frame().vertices.size() == vertices);
  Session fresh;
  auto replay = s.document().objects;
  CHECK(s.setObjects(replay) && fresh.setObjects(replay));
  CHECK(s.undo() && s.document() == before && s.redo());
  CHECK(s.document().objects == replay && s.worldTransform(leaf) == world);
  CHECK(s.frame().vertices.size() == vertices);
}
static void checkReplayValidation() {
  Session s;
  std::vector<Object> pair{{1, {{}, 0, .19}, {1, 0, 0}},
                           {2, {{}, 0, .53}, {0, 1, 0}, 1}};
  CHECK(s.setObjects(pair));
  checkScaleBoundary(s, 2);
  pair[1].transform.scale = 1.06;
  auto chain = pair;
  chain.push_back({3, {{}, 0, .5}, {0, 0, 1}, 2});
  CHECK(s.setObjects(chain));
  checkScaleBoundary(s, 3);

  // A scale edit must preserve the exact local translation at its limit.
  CHECK(s.setObjects({{1, {{}, 0, .11}, {1, 0, 0}},
                      {2, {{20,0,0}, 0, 1}, {0, 1, 0}, 1}}));
  CHECK(s.select(2) && s.operation({Tool::Scale, 2}));
  CHECK(s.localTransform(2)->position.x == 20);
  CHECK(!s.operation({Tool::AxisX, .01}));

  // Each instance emits 8,332 quads. Only the parent includes the last
  // three triangles until a rounded child scale puts them on the clip plane.
  // That would grow 99,993 vertices to 100,002, beyond the frame budget.
  CHECK(s.setObjects(pair));
  Mesh mesh;
  for (int i=0; i<8332; ++i)
    for (Vec3 p : {Vec3{-2,-1,0}, Vec3{1,-1,0}, Vec3{1,1,0}}) mesh.vertices.push_back(p);
  for (int i=0; i<3; ++i)
    for (Vec3 p : {Vec3{-1,0,0}, Vec3{-1,1,0}, Vec3{-1,0,1}}) mesh.vertices.push_back(p);
  CHECK(s.clipping({true, {1,0,0}, -std::nextafter(.2, 0.)}));
  CHECK(s.accept({s.currentWork(), mesh, false}));
  CHECK(s.frame().vertices.size() == 99993);
  checkScaleBoundary(s, 2);
}
static void checkRepeatedScene() {
  Session s;
  CHECK(s.setObjects(fixture()));
  auto second=s.createView();
  CHECK(second && s.select(0));
  auto revision=s.frame().revision;
  auto builds=s.counters().frameBuilds;
  auto history=s.undoCount();
  for (int i=0;i<10;++i) {
    CHECK(s.activateView(i%2 ? 1 : second));
    CHECK(s.setObjects(fixture()));
    CHECK(!s.frame().vertices.empty());
  }
  CHECK(s.selection()==0 && s.revision()==revision);
  CHECK(s.counters().frameBuilds==builds && s.undoCount()==history);

  CHECK(s.select(10));
  auto p=project({.6,0,0},s.camera(),s.viewport());
  CHECK(s.begin(Tool::AxisX,p.x,p.y));
  CHECK(s.preview({Tool::AxisX,.5}));
  auto preview=s.worldTransform(405);
  CHECK(s.activateView(second) && s.setObjects(fixture()));
  CHECK(s.gesture() && s.worldTransform(405)==preview);
  CHECK(s.activateView(1) && s.commit() && s.undo());
  CHECK(s.setObjects(fixture()) && s.redoCount()==1);

  CHECK(s.parameter(.26));
  auto work=s.currentWork();
  CHECK(s.setObjects(fixture()));
  CHECK(s.accept({work,generate(work.parameter),false}));
  // Equality includes order and appearance. Real edits still invalidate.
  auto changed=fixture();
  changed[0].color.y=.4;
  auto before=s.revision();
  CHECK(s.setObjects(changed));
  CHECK(s.revision().document==before.document+1);
  CHECK(s.document().objects==changed);
  std::swap(changed[0],changed[1]);
  CHECK(s.setObjects(changed) && s.document().objects==changed);
  CHECK(s.undo() && s.undo() && s.document().objects==fixture());
  s.dispose();
  CHECK(!s.setObjects(fixture()));
}
static void checkRejectedNumericEdits() {
  Session s;
  auto second = s.createView();
  CHECK(second && s.setObjects(fixture()) && s.parameter(.4));
  auto reduced = fixture();
  reduced.pop_back();
  CHECK(s.setObjects(reduced) && s.undo() && s.select(405));
  auto work = s.currentWork();
  auto before = s.document();
  auto revision = s.frame().revision;
  auto vertices = s.frame().vertices.size();
  auto builds = s.counters().frameBuilds;
  CHECK(s.activateView(second) && s.select(405));
  CHECK(!s.operation({Tool::AxisX, 0}));
  CHECK(!s.operation({Tool::Scale, 1}));
  CHECK(!s.operation({Tool::AxisX, 1e-10}));
  CHECK(s.activateView(1));
  CHECK(s.frameCurrent(revision));
  CHECK(s.frame().vertices.size() == vertices && s.counters().frameBuilds == builds);
  CHECK(!s.gesture() && s.document() == before && s.selection() == 405);
  CHECK(s.accept({work, generate(work.parameter), false}));
  CHECK(s.redo() && !s.worldTransform(405));
}
int main() {
  checkRejectedNumericEdits();
  checkReplayValidation();
  checkRepeatedScene();
  Session s;
  CHECK(s.setObjects(fixture()));
  CHECK(s.worldTransform(72)->position == (Vec3{world({1,0,0},s.document().objects[1].transform)}));
  CHECK(near(s.worldTransform(405)->position.x,-.75));
  CHECK(near(s.worldTransform(405)->position.y,1.5));
  CHECK(near(s.worldTransform(405)->scale,.375));
  auto baseline=s.document(); auto rev=s.revision();
  for (int mode=0;mode<7;++mode) {
    auto bad=fixture();
    switch(mode) {
      case 0:bad[0].parent=999;break;
      case 1:bad[1].parent=405;break;
      case 2:bad[0].parent=72;break;
      case 3:bad[0].id=10;break;
      case 4:bad[0].id=0;break;
      case 5:bad[0].transform.scale=5;break; // composed scale > 5
      case 6:bad[0].transform.position.x=NAN;break;
    }
    CHECK(!s.setObjects(bad)); CHECK(s.document()==baseline); CHECK(s.revision()==rev);
  }
  auto ids=fixture(); std::reverse(ids.begin(),ids.end());
  CHECK(s.setObjects(ids)); CHECK(s.select(405)); CHECK(s.selection()==405);
  auto child=*s.worldTransform(405);
  CHECK(s.select(10)); CHECK(s.operation({Tool::AxisX,.5}));
  CHECK(near(s.worldTransform(405)->position.x,child.position.x+.5));
  CHECK(s.undo()); CHECK(near(s.worldTransform(405)->position.x,child.position.x));
  CHECK(s.redo()); CHECK(s.undo());
  CHECK(s.select(72)); CHECK(s.operation({Tool::AxisX,.3}));
  CHECK(near(s.localTransform(72)->position.y,-.2));
  CHECK(s.undo());
  auto second=s.createView(); CHECK(second);
  auto vertices=s.frame().vertices.data(); auto triangles=s.frame().triangles.data();
  auto builds=s.counters().frameBuilds; auto geom=s.counters().builds;
  CHECK(s.activateView(second));
  Camera orthographic{Projection::Orthographic,0,0,7,{}};
  CHECK(s.setCamera(orthographic)); CHECK(s.setViewport({700,30,400,300,1}));
  CHECK(s.frame().vertices.data()==vertices); CHECK(s.frame().triangles.data()==triangles);
  CHECK(s.counters().frameBuilds==builds); CHECK(s.counters().builds==geom);
  auto secondRevision=s.revision();
  auto secondFrame=s.frame().revision;
  CHECK(s.activateView(1)); s.orbit(.2,.1); CHECK(s.camera().projection==Projection::Perspective);
  CHECK(!s.frameCurrent(secondFrame));
  CHECK(s.frame().vertices.data()==vertices); CHECK(s.activateView(second));
  CHECK(s.camera()==orthographic); CHECK(s.revision()==secondRevision);
  CHECK(s.select(10)); auto pivot=*s.worldTransform(10);
  auto p=project(pivot.position+Vec3{.6,0,0},s.camera(),s.viewport());
  auto history=s.undoCount();
  CHECK(s.pointerDown(Tool::AxisX,p.x,p.y)==Route::Manipulation);
  CHECK(s.pointerMove(p.x+25,p.y,false)); auto preview=*s.worldTransform(405);
  CHECK(s.undoCount()==history); CHECK(s.activateView(1));
  s.orbit(.01,0); CHECK(s.gesture().has_value());
  CHECK(s.worldTransform(405)==preview); CHECK(!s.pointerMove(p.x+40,p.y,false)); CHECK(!s.pointerUp());
  CHECK(s.pointerDown(Tool::Orbit,320,200)==Route::Rejected);
  CHECK(s.gesture().has_value());
  CHECK(s.activateView(second)); CHECK(s.pointerUp()); CHECK(s.undoCount()==history+1);
  CHECK(s.activateView(1)); CHECK(s.undo());
  CHECK(s.activateView(second));
  CHECK(s.pointerDown(Tool::AxisX,p.x,p.y)==Route::Manipulation);
  CHECK(s.pointerMove(p.x+25,p.y,true)); s.captureLost(); CHECK(!s.pointerUp()); CHECK(s.undoCount()==history);
  CHECK(s.setProbe(0,10,{0,0,0})); CHECK(s.setProbe(1,72,{0,0,0})); CHECK(near(s.measurement()->distance,1.5));
  CHECK(s.select(10)); CHECK(s.operation({Tool::AxisX,.75})); CHECK(near(s.measurement()->distance,1.5));
  CHECK(s.select(72)); CHECK(s.operation({Tool::AxisY,.25})); CHECK(near(s.measurement()->distance,1.75));
  CHECK(!s.setProbe(2,10,{})); CHECK(!s.setProbe(0,999,{})); CHECK(!s.setProbe(0,10,{NAN,0,0}));
  CHECK(s.undo()); CHECK(s.undo());
  // Known axial ray intersects unclipped surface; clipping uses the very same triangles.
  CHECK(s.setObjects({{1,{}, {1,.3,.2}}})); CHECK(!s.measurement());
  CHECK(s.setCamera(orthographic)); CHECK(s.setViewport({0,0,600,400,1}));
  CHECK(s.probe(300,200)); CHECK(s.probe(320,200)); CHECK(s.measurement()->distance>0);
  CHECK(s.clipping({true,{0,0,-2},0}));
  auto clippedBuilds=s.counters().frameBuilds;
  for (const auto &t:s.frame().triangles)
    for (auto vertex:{t.a,t.b,t.c}) CHECK(vertex.z<=1e-8);
  CHECK(s.counters().frameBuilds==clippedBuilds+1);
  auto ray=*unproject(300,200,s.camera(),s.viewport()); auto hit=pick(ray,s.frame().triangles);
  CHECK(hit.id==1); CHECK(hit.point.z<=0); // no artificial clipping cap
  CHECK(s.probe(300,200)); CHECK(!s.probe(-1,200));
  auto clipBefore=s.document();
  CHECK(!s.clipping({true,{0,0,0},0})); CHECK(!s.clipping({true,{NAN,0,0},0})); CHECK(!s.clipping({true,{1,0,0},INFINITY}));
  CHECK(s.document()==clipBefore); CHECK(s.undo()); CHECK(!s.document().clip.enabled); CHECK(s.redo());
  CHECK(s.clipping({true,{0,0,1},40})); CHECK(s.frame().vertices.empty()); CHECK(!s.probe(300,200));
  CHECK(s.undo()); CHECK(!s.frame().vertices.empty());
  // Eleven instances fit the real output budget even though twice the source does not.
  std::vector<Object> crowded;
  for (uint64_t id=1; id<=11; ++id) crowded.push_back({id,{}, {1,.3,.2}});
  CHECK(s.clipping({true,{1,0,0},40}));
  CHECK(s.setObjects(crowded));
  CHECK(s.frame().vertices.empty());
  CHECK(s.clipping({false,{1,0,0},0}));
  CHECK(s.frame().vertices.size()==11*4560);
  CHECK(s.clipping({true,{1,0,0},.67}));
  CHECK(!s.frame().vertices.empty()); CHECK(s.frame().vertices.size()<11*4560);
  for (const auto &t:s.frame().triangles) {
    CHECK(t.id>=1 && t.id<=11);
    CHECK(t.a.x>=.67-1e-10 && t.b.x>=.67-1e-10 && t.c.x>=.67-1e-10);
    CHECK(dot(cross(t.b-t.a,t.c-t.a),t.a+t.b+t.c)<0); // Retain source winding.
  }
  CHECK(s.clipping({true,{1,0,0},0}));
  CHECK(!s.frame().vertices.empty()); CHECK(s.frame().vertices.size()<=maxVertices);
  CHECK(s.clipping({true,{1,0,0},40})); CHECK(s.frame().vertices.empty());
  CHECK(s.clipping({false,{1,0,0},0}));
  CHECK(s.setObjects({{1,{}, {1,.3,.2}}}));
  // Independent analytic fixture: x>=0 cuts this area-2 triangle to an area-1.5 quad.
  Mesh cut; cut.parameter=s.displayedParameter();
  for (int i=0;i<2000;++i) for (Vec3 p:{Vec3{-1,-1,0},Vec3{1,-1,0},Vec3{1,1,0}}) cut.vertices.push_back(p);
  CHECK(s.accept({s.currentWork(),cut,false}));
  CHECK(s.clipping({true,{1,0,0},40})); CHECK(s.setObjects(crowded));
  auto saved=s.document(); auto savedRevision=s.revision();
  auto savedUndo=s.undoCount(), savedRedo=s.redoCount();
  CHECK(!s.clipping({true,{1,0,0},0})); // 132,000 actual output vertices.
  CHECK(s.document()==saved && s.revision()==savedRevision);
  CHECK(s.undoCount()==savedUndo && s.redoCount()==savedRedo);
  CHECK(s.frame().vertices.empty());
  crowded.resize(7); CHECK(s.setObjects(crowded));
  CHECK(s.clipping({true,{1,0,0},0}));
  CHECK(s.frame().vertices.size()==84000);
  double area=0; std::array<size_t,8> perID{};
  for (const auto &t:s.frame().triangles) {
    CHECK(t.id>=1 && t.id<=7); ++perID[t.id];
    auto n=cross(t.b-t.a,t.c-t.a); CHECK(n.z>0 && near(n.x,0) && near(n.y,0));
    CHECK(t.a.x>=0 && t.b.x>=0 && t.c.x>=0); area+=n.z/2;
  }
  CHECK(near(area,7*2000*1.5));
  for(size_t id=1;id<=7;++id) CHECK(perID[id]==4000);
  saved=s.document(); savedRevision=s.revision(); savedUndo=s.undoCount(); savedRedo=s.redoCount();
  for(uint64_t id=8;id<=11;++id) crowded.push_back({id,{}, {1,.3,.2}});
  CHECK(!s.setObjects(crowded));
  CHECK(s.document()==saved && s.revision()==savedRevision);
  CHECK(s.undoCount()==savedUndo && s.redoCount()==savedRedo);
  crowded.resize(maxObjects+1); CHECK(!s.setObjects(crowded));
  CHECK(s.clipping({false,{1,0,0},0}));
  CHECK(s.accept({s.currentWork(),generate(s.displayedParameter()),false}));
  CHECK(s.setObjects({{1,{}, {1,.3,.2}}}));
  CHECK(!s.setProbe(0,1,{2.01,0,0}));
  // Budget remains an invariant through transform previews and incoming work.
  {
    Session bounded; CHECK(bounded.setObjects({}));
    Mesh asymmetric;
    for(int i=0;i<2000;++i) for(Vec3 p:{Vec3{-1,-1,0},Vec3{1,-1,0},Vec3{.5,1,0}}) asymmetric.vertices.push_back(p);
    CHECK(bounded.accept({bounded.currentWork(),asymmetric,false}));
    CHECK(bounded.clipping({true,{1,0,0},0}));
    std::vector<Object> positioned;
    for(uint64_t id=1;id<=11;++id) positioned.push_back({id,{{id<=5?0.:-.75,0,0},0,1},{1,.3,.2}});
    CHECK(bounded.setObjects(positioned)); CHECK(bounded.frame().vertices.size()==96000);
    CHECK(bounded.select(6)); auto before=bounded.document();
    auto undo=bounded.undoCount(),redo=bounded.redoCount(); auto operationRevision=bounded.revision();
    CHECK(!bounded.operation({Tool::AxisX,.75})); CHECK(!bounded.gesture());
    CHECK(bounded.document()==before && bounded.undoCount()==undo && bounded.redoCount()==redo);
    CHECK(bounded.revision()==operationRevision);
    CHECK(bounded.frame().vertices.size()==96000);
    auto revision=bounded.revision();
    auto tooLarge=asymmetric; tooLarge.vertices.insert(tooLarge.vertices.end(),asymmetric.vertices.begin(),asymmetric.vertices.end());
    CHECK(!bounded.accept({bounded.currentWork(),tooLarge,false}));
    CHECK(bounded.document()==before && bounded.revision()==revision);
    CHECK(bounded.undoCount()==undo && bounded.redoCount()==redo);
  }
  // Stale work rejected across linked views, even when originating view is disposed.
  CHECK(s.parameter(.3,100)); auto stale=s.currentWork();
  CHECK(s.activateView(1)); CHECK(s.parameter(.4,100)); auto latest=s.currentWork();
  CHECK(!s.accept({stale,generate(stale.parameter),false}));
  auto beforeGeneration=s.revision().generation; s.dispose(); CHECK(s.state()==State::Disposed);
  CHECK(s.activateView(second)); CHECK(s.state()==State::Computing); CHECK(s.revision().generation==beforeGeneration);
  CHECK(s.accept({latest,generate(latest.parameter),false})); CHECK(s.state()==State::Ready); CHECK(!s.measurement());
  auto accepted=s.counters().accepted;
  CHECK(s.activateView(1)); s.recreate(); CHECK(s.state()==State::Ready); CHECK(s.counters().accepted==accepted);
  s.removeView(1); CHECK(s.activateView(second)); CHECK(s.viewCount()==1); CHECK(s.frame().vertices.size()>0);
  for (int i=0;i<15;++i) CHECK(s.createView()); CHECK(!s.createView()); CHECK(!s.activateView(999));
  CHECK(s.select(1));
  for (int i=0;i<80;++i) CHECK(s.operation({Tool::RotateZ,.01})); CHECK(s.undoCount()==maxHistory);
  printf("PASS assembly hierarchy/shared views/probes/clipping/lifecycle: %d assertions\n",checks);
}
