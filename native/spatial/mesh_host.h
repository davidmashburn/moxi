/* Offscreen mesh rendering. Handles own their data until released. Frame bytes
   are premultiplied sRGB in top-down RGBA order and remain valid with the
   frame. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef enum { SPBackendBridge, SPBackendSceneKit } SPBackend;
typedef enum { SPCameraPerspective, SPCameraOrthographic } SPCamera;
typedef struct {
  uint64_t scene, camera, geometry, viewport, generation;
} SPRevision;
typedef struct {
  SPCamera kind;
  float yaw, pitch, distance, panX, panY;
  float nearPlane, farPlane, verticalFovDegrees;
  float clearColor[4]; // Linear premultiplied RGBA.
} SPView;
typedef struct {
  double encode_ms, wait_ms, gpu_ms, readback_ms, frame_ms, transfer_ms,
      alpha_ms;
} SPTiming;
enum { SPMaxPixels = 2048, SPMaxVertices = 2 * 1024 * 1024 };

typedef struct {
  float position[4], color[4];
} SPMeshVertex;
void *sp_renderer_create(SPBackend backend);
void sp_release(void *handle);
int sp_upload(void *renderer, const SPMeshVertex *vertices, size_t count);
void *sp_render(void *renderer, int width, int height, SPView view,
                SPRevision revision);
size_t sp_submissions(void *renderer);
size_t sp_uploads(void *renderer);
size_t sp_vertices(void *renderer);
const char *sp_device(void *renderer);
const uint8_t *sp_bytes(void *frame);
int sp_width(void *frame);
SPRevision sp_revision(void *frame);
SPTiming sp_timing(void *frame);
void sp_present(void *frame, int resource_id, double width, double height);
float sp_project_depth(SPView view, float z);
#ifdef __cplusplus
}
#endif
