#include "../../native/spatial/panel.hpp"
#include <cassert>
#include <cstdio>
#include <algorithm>
#include <optional>
using namespace moxi::spatial;
// Independent screen-triangle oracle uses uploaded float vertices and the render
// matrix, then perspective-correct barycentric UV interpolation (no ray helpers).
struct RasterHit { double x,y; };
static std::optional<RasterHit> raster(const Panel &panel,const Frame &f,ClipPlane clip,double x,double y) {
  auto mesh=panel.vertices(f,clip);
  struct P { double x,y,w,z,u,v; };
  for(size_t i=0;i<mesh.size();i+=3) {
    P p[3]; bool depth=true;
    for(int j=0;j<3;++j) {
      double q[4]{};
      for(int row=0;row<4;++row) for(int col=0;col<4;++col) q[row]+=f.matrix[col*4+row]*mesh[i+j].position[col];
      if(q[3]<=0 || q[2]<0 || q[2]>q[3]) depth=false;
      p[j]={f.viewport.x+(q[0]/q[3]+1)*f.viewport.width/2,
            f.viewport.y+(1-q[1]/q[3])*f.viewport.height/2,q[3],q[2],mesh[i+j].color[0],mesh[i+j].color[1]};
    }
    if(!depth) continue;
    auto edge=[](P a,P b,double x,double y){return (b.x-a.x)*(y-a.y)-(b.y-a.y)*(x-a.x);};
    double det=edge(p[0],p[1],p[2].x,p[2].y);
    if(std::abs(det)<1e-14) continue;
    double a=edge(p[1],p[2],x,y)/det,b=edge(p[2],p[0],x,y)/det,c=1-a-b;
    // Float upload and matrix rounding are separately bounded below in local pixels.
    if(std::min({a,b,c}) < -1e-4) continue;
    double w=a/p[0].w+b/p[1].w+c/p[2].w;
    return RasterHit{(a*p[0].u/p[0].w+b*p[1].u/p[1].w+c*p[2].u/p[2].w)/w*panel.pose.width,
                     (a*p[0].v/p[0].w+b*p[1].v/p[1].w+c*p[2].v/p[2].w)/w*panel.pose.height};
  }
  return {};
}
static void obliqueOracle() {
  Session session; assert(session.setObjects({}));
  Camera camera; camera.yaw=camera.pitch=0; camera.distance=6;
  Viewport viewport{20,30,640,480,1};
  assert(session.setCamera(camera)); assert(session.setViewport(viewport));
  auto f=session.frame(); Panel panel; size_t checked=0; double maxError=0;
  for(auto projection:{Projection::Perspective,Projection::Orthographic}) {
    camera.projection=projection; assert(session.setCamera(camera)); f=session.frame();
    for(auto pose:{PanelPose{},PanelPose{{-1,1,0},{2,.3,.5},{.4,-2,.7}},
                   PanelPose{{-.005,.00025,0},{.01,0,0},{0,-.0005,.01}}}) {
      assert(panel.configure(pose));
      for(double x:{0.,100.,200.,300.,400.}) for(double y:{0.,60.,120.,180.,240.}) {
        auto screen=project(panel.point(x,y),camera,viewport);
        assert(screen.state==AnchorState::Visible);
        auto reference=raster(panel,f,{},screen.x,screen.y); assert(reference);
        auto hit=panel.route(PanelPhase::Probe,screen.x,screen.y,f,{});
        assert(hit.result==PanelResult::Hit);
        double error=std::max(std::abs(hit.x-reference->x),std::abs(hit.y-reference->y));
        maxError=std::max(maxError,error); assert(error<.01);
        assert(std::abs(hit.x-x)<1e-6 && std::abs(hit.y-y)<1e-6); ++checked;
      }
      for(double x:{-1.,401.}) {
        auto screen=project(panel.point(x,120),camera,viewport);
        assert(!raster(panel,f,{},screen.x,screen.y));
        assert(panel.route(PanelPhase::Probe,screen.x,screen.y,f,{}).result==PanelResult::Outside);
      }
    }
    assert(panel.configure({{-1,1,0},{2,.3,.5},{.4,-2,.7}}));
    ClipPlane clip{true,{1,0,0},0};
    for(double x:{50.,350.}) {
      auto screen=project(panel.point(x,120),camera,viewport);
      bool visible=bool(raster(panel,f,clip,screen.x,screen.y));
      auto hit=panel.route(PanelPhase::Probe,screen.x,screen.y,f,clip);
      assert((hit.result==PanelResult::Hit)==visible);
      if(!visible) assert(hit.result==PanelResult::Hidden);
    }
    // Whole-panel near-plane policy: one crossing corner hides both triangles and hits.
    assert(panel.configure({{-.1,.1,5.8},{.2,0,.15},{0,-.2,0}}));
    assert(panel.vertices(f,{}).empty());
    auto screen=project(panel.point(0,0),camera,viewport);
    assert(panel.route(PanelPhase::Probe,screen.x,screen.y,f,{}).result==PanelResult::Hidden);
    // Exactly tangent plane has no rasterized area or ray hit.
    assert(panel.configure({{0,1,0},{0,0,1},{0,-2,0}}));
    screen=project(panel.point(200,120),camera,viewport);
    assert(!raster(panel,f,{},screen.x,screen.y));
    assert(panel.route(PanelPhase::Probe,screen.x,screen.y,f,{}).result!=PanelResult::Hit);
  }
  printf("PASS oblique rendered-triangle oracle: %zu grid hits, max local error %.9g px\n",checked,maxError);
}
int main() {
  obliqueOracle();
  Session session;
  assert(session.setObjects({}));
  Camera camera; camera.yaw=0; camera.pitch=0; camera.distance=6;
  assert(session.setCamera(camera));
  auto f=session.frame();
  Panel panel;
  assert(panel.configure({}));
  auto p=project(panel.point(100,100),f.camera,f.viewport);
  assert(panel.route(PanelPhase::Down,p.x,p.y,f,{}).result==PanelResult::Hit);
  auto outside=project(panel.point(500,100),f.camera,f.viewport);
  auto hit=panel.route(PanelPhase::Move,outside.x,outside.y,f,{});
  assert(hit.result==PanelResult::Hit && std::abs(hit.x-500)<1e-6 && panel.captured);
  assert(panel.route(PanelPhase::Up,outside.x,outside.y,f,{}).result==PanelResult::Hit);
  assert(!panel.captured);
  assert(panel.route(PanelPhase::Probe,outside.x,outside.y,f,{}).result==PanelResult::Outside);
  assert(panel.route(PanelPhase::Down,p.x,p.y,f,{}).result==PanelResult::Hit);
  auto stale=f; stale.revision.lifecycle++;
  assert(panel.route(PanelPhase::Move,p.x,p.y,stale,{}).result==PanelResult::Stale);
  assert(!panel.captured);
  panel.cancel(); assert(panel.route(PanelPhase::Move,p.x,p.y,f,{}).result==PanelResult::Idle);
  assert(panel.mapRay({{0,0,1},{1,0,0}},f,{},false).result==PanelResult::Invalid);
  assert(panel.mapRay({{0,0,1},{0,0,0}},f,{},false).result==PanelResult::Invalid);
  assert(panel.mapRay({{0,0,1},{0,0,-2}},f,{},false).result==PanelResult::Invalid);
  assert(panel.mapRay({{NAN,0,1},{0,0,-1}},f,{},false).result==PanelResult::Invalid);
  auto invalid=panel.pose; invalid.down=invalid.right;
  assert(!panel.configure(invalid));
  invalid=panel.pose; invalid.width=NAN; assert(!panel.configure(invalid));
  invalid=panel.pose; invalid.height=20.5; assert(!panel.configure(invalid));
  invalid=panel.pose; invalid.origin.z=5.95; assert(panel.configure(invalid));
  assert(panel.vertices(f,{}).empty());
  assert(panel.route(PanelPhase::Probe,p.x,p.y,f,{}).result==PanelResult::Hidden);
  invalid.origin.z=7; assert(panel.configure(invalid)); assert(panel.vertices(f,{}).empty());
  assert(panel.configure({}));
  ClipPlane clip{true,{1,0,0},0};
  assert(panel.route(PanelPhase::Down,p.x,p.y,f,clip).result==PanelResult::Hidden);
  auto vertices=panel.vertices(f,clip); assert(vertices.size()==6);
  for(auto v:vertices) assert(v.position[0]>=0 && v.color[0]>=.5);
  auto obstruction=f;
  obstruction.triangles={{{-2,-2,1},{2,-2,1},{0,2,1},7}};
  auto center=project({0,0,0},camera,f.viewport);
  assert(panel.route(PanelPhase::Down,center.x,center.y,obstruction,{}).result==PanelResult::Hidden);
  assert(!panel.captured);
  assert(panel.route(PanelPhase::Down,p.x,p.y,f,{}).result==PanelResult::Hit);
  assert(panel.route(PanelPhase::Move,center.x,center.y,obstruction,{}).result==PanelResult::Hidden);
  assert(!panel.captured);
  assert(panel.route(PanelPhase::Up,p.x,p.y,f,{}).result==PanelResult::Idle);
  obstruction.triangles={{{-2,-2,0},{2,-2,0},{0,2,0},7}};
  assert(panel.route(PanelPhase::Probe,center.x,center.y,obstruction,{}).result==PanelResult::Hidden);
  for(double scale : {.5,1.,2.}) {
    auto scaled=f; scaled.viewport.scale=scale;
    auto h=panel.route(PanelPhase::Probe,p.x,p.y,scaled,{});
    assert(h.result==PanelResult::Hit && std::abs(h.x-100)<1e-6);
  }
  puts("PASS D08 portable plane: perspective, capture, cancel, stale lifecycle, parallel/degenerate/nonfinite, near/behind, clip/occlusion, scale");
}
