#pragma once
#include "../../native/spatial/mesh_host.h"
#include <array>
#include <vector>
constexpr int MaxObjects = 256;
inline SPView defaultView() {
  return {SPCameraPerspective,  .38f, .24f, 5, 0, 0, .1f, 100.f, 45.f,
          {.1f, .15f, .2f, .5f}};
}
inline bool uploadFixture(void *renderer, size_t objects, size_t repeats,
                          bool reverse) {
  if (!objects || objects > MaxObjects || !repeats || repeats > 128)
    return false;
  constexpr int indices[] = {4, 5, 6, 4, 6, 7, 1, 0, 3, 1, 3, 2,
                             0, 4, 7, 0, 7, 3, 5, 1, 2, 5, 2, 6,
                             3, 7, 6, 3, 6, 2, 0, 1, 5, 0, 5, 4};
  constexpr float corners[8][3] = {{-1, -1, -1}, {1, -1, -1}, {1, 1, -1},
                                   {-1, 1, -1},  {-1, -1, 1}, {1, -1, 1},
                                   {1, 1, 1},    {-1, 1, 1}};
  std::vector<SPMeshVertex> vertices;
  vertices.reserve(objects * 36 * repeats);
  for (size_t index = 0; index < objects; index++) {
    size_t obj = reverse ? objects - 1 - index : index;
    std::array<float, 3> center =
        obj == 0 ? std::array<float, 3>{-.28f, 0, .5f}
                 : std::array<float, 3>{.3f + (obj % 8) * .16f,
                                        .18f + (obj / 8) * .12f,
                                        -.55f - (obj % 5) * .1f};
    std::array<float, 3> color = obj == 0
                                     ? std::array<float, 3>{1, .14f, .035f}
                                     : std::array<float, 3>{.035f, .55f, .92f};
    for (size_t repeat = 0; repeat < repeats; repeat++)
      for (int i = 0; i < 36; i++) {
        SPMeshVertex vertex{};
        for (int j = 0; j < 3; j++) {
          vertex.position[j] = corners[indices[i]][j] * .65f + center[j];
          vertex.color[j] = color[j] * (1.f - i / 6 * .09f);
        }
        vertex.position[3] = vertex.color[3] = 1;
        vertices.push_back(vertex);
      }
  }
  return sp_upload(renderer, vertices.data(), vertices.size());
}
