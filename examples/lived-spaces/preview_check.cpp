#include "preview.hpp"
#include <cstdio>
#include <cstdlib>
using namespace exhibition;

static void require(bool ok, const char *claim) {
  if (!ok) {
    std::fprintf(stderr, "FAIL: %s\n", claim);
    std::exit(1);
  }
}
// Compute the plane intersection independently of the triangle picker.
struct PlaneBand { double low, high; };
static bool planeBlocked(Vec3 start, const std::vector<PlaneBand> &bands) {
  if (start.x > 0)
    return false;
  const double u = -start.x / (3 - start.x);
  if (u < 0 || u >= 1)
    return false;
  const double y = start.y + u * (1 - start.y);
  const double z = start.z * (1 - u);
  if (y < 0 || y > 2)
    return false;
  for (auto band : bands)
    if (z >= band.low - 1e-12 && z <= band.high + 1e-12)
      return true;
  return false;
}
static double independentLight(int peak, double time) {
  if (time <= peak - 2 || time >= peak + 4)
    return 0;
  return time < peak ? (time - peak + 2) / 2 : (peak + 4 - time) / 4;
}
static bool stripClear(Score score, Path path, double time) {
  const auto spans = visibilitySpans(score, path);
  for (const auto &span : spans)
    if (time >= span.begin && time < span.end)
      return span.clear;
  return spans.back().clear;
}
static std::vector<Triangle> bandMesh(const std::vector<PlaneBand> &bands) {
  std::vector<Triangle> mesh;
  for (auto band : bands) {
    const Vec3 a{0, 0, band.low}, b{0, 2, band.low},
               c{0, 2, band.high}, d{0, 0, band.high};
    mesh.push_back({a, b, c, 1});
    mesh.push_back({a, c, d, 1});
  }
  return mesh;
}
static void checkCrossings() {
  constexpr double aspect = 328. / 101;
  constexpr double delta = 1e-6;
  size_t probes = 0, crossings = 0, stripMismatches = 0, shortProbes = 0;
  double maxBoundaryError = 0;
  for (auto path : {Path::North, Path::South}) {
    for (int partition = -2; partition <= 2; ++partition) {
      const std::vector<PlaneBand> bands{{partition - 1.5, partition + 1.5}};
      const double end = duration(path), planeTime = 4 * end / 7;
      const double side = path == Path::North ? 2. : -2.;
      std::vector<double> events{0, end, planeTime};
      // Solve segment-plane edge crossings separately from visibilitySpans.
      for (double edge : {partition - 1.5, partition + 1.5}) {
        const double x = 3 - 3 * side / edge;
        const double time = (x + 4) * end / 7;
        if (time > 0 && time < planeTime)
          events.push_back(time);
      }
      std::sort(events.begin(), events.end());
      for (double event : events) {
        const bool before = !planeBlocked(eye(path, event - delta), bands);
        const bool after = !planeBlocked(eye(path, event + delta), bands);
        if (event > 0 && event < end && before != after) {
          ++crossings;
          bool foundBoundary = false;
          for (const auto &span : visibilitySpans({partition, 6}, path))
            foundBoundary = foundBoundary || std::abs(span.end - event) < 1e-12;
          require(foundBoundary, "exact strip boundary matches independent crossing");
          const double sampledBoundary = std::floor(event * 10 + .5) / 10;
          maxBoundaryError = std::max(maxBoundaryError,
                                     std::abs(sampledBoundary - event));
          std::printf("crossing,%s,%d,%.12f,sampled=%.12f\n",
                      path == Path::North ? "North" : "South", partition,
                      event, sampledBoundary);
        }
        for (double offset : {-delta, 0., delta}) {
          const double time = std::clamp(event + offset, 0., end);
          const bool clear = !planeBlocked(eye(path, time), bands);
          const VisitorPreview preview({partition, 6}, path, time);
          require(clear == visible({partition, 6}, path, time),
                  "exact crossing agrees with independent finite segment");
          require(preview.sample(0, 0, aspect).surface ==
                      (clear ? PreviewSurface::ExhibitMarker : PreviewSurface::Partition),
                  "preview center agrees immediately before, at and after crossing");
          // Spans describe open intervals; closed wall-edge points use cursor.
          if (offset != 0 && clear != stripClear({partition, 6}, path, time))
            ++stripMismatches;
          for (int peak = 2; peak <= 9; ++peak) {
            const double expected = independentLight(peak, time);
            require(std::abs(light({partition, peak}, time) - expected) < 1e-12 &&
                    std::abs(VisitorPreview({partition, peak}, path, time).intensity -
                             expected) < 1e-12,
                    "crossing light agrees with independent envelope");
          }
          ++probes;
        }
      }
      const auto spans = visibilitySpans({partition, 6}, path);
      require(spans.front().begin == 0 && spans.back().end == end,
              "exact strip covers route endpoints");
      for (size_t i = 0; i < spans.size(); ++i) {
        const auto &span = spans[i];
        require(std::isfinite(span.begin) && std::isfinite(span.end) &&
                    span.begin < span.end, "strip intervals have finite positive extent");
        if (i)
          require(spans[i - 1].end == span.begin &&
                      spans[i - 1].clear != span.clear,
                  "strip intervals are contiguous and merged");
        for (double fraction : {.001, .25, .5, .75, .999}) {
          const double time = span.begin + fraction * (span.end - span.begin);
          require(span.clear == !planeBlocked(eye(path, time), bands),
                  "each exact strip interval agrees with independent geometry");
        }
      }
    }
    // A synthetic split wall, not an editable Score: a 30 ms reveal wholly
    // between midpoint samples 3.95 and 4.05. This is a negative sampling control.
    const double open = 4.01, close = 4.04;
    auto planeZ = [&](double time) {
      const auto start = eye(path, time);
      return start.z * 3 / (3 - start.x);
    };
    const double low = std::min(planeZ(open), planeZ(close));
    const double high = std::max(planeZ(open), planeZ(close));
    const std::vector<PlaneBand> bands{{-3, low}, {high, 3}};
    const auto mesh = bandMesh(bands);
    for (double event : {open, close})
      for (double offset : {-delta, 0., delta}) {
        const double time = event + offset;
        const bool clear = !planeBlocked(eye(path, time), bands);
        VisitorPreview preview({}, path, time);
        preview.wall = mesh;
        require(preview.sample(0, 0, aspect).surface ==
                    (clear ? PreviewSurface::ExhibitMarker : PreviewSurface::Partition),
                "short synthetic reveal before/at/after agrees with plane oracle");
        ++shortProbes;
      }
    require(!planeBlocked(eye(path, (open + close) / 2), bands) &&
                planeBlocked(eye(path, 3.95), bands) &&
                planeBlocked(eye(path, 4.05), bands),
            "30 ms synthetic reveal is wholly missed by midpoint samples");
    std::printf("synthetic_short_reveal,%s,%.2f,%.2f,midpoints_miss=1\n",
                path == Path::North ? "North" : "South", open, close);
  }
  require(crossings == 6 && shortProbes == 12,
          "both routes and every allowed partition contribute expected coverage");
  std::printf("visibility,probes=%zu,crossings=%zu,strip_mismatches=%zu,"
              "max_sampled_boundary_error_ms=%.6f,synthetic_probes=%zu\n",
              probes, crossings, stripMismatches, 1000 * maxBoundaryError, shortProbes);
  require(stripMismatches == 0,
          "strip agrees with exact visibility immediately around every crossing");
}

int main() {
  constexpr double aspect = 328. / 101;
  size_t cases = 0;
  for (auto path : {Path::North, Path::South}) {
    for (int partition = -2; partition <= 2; ++partition) {
      for (int tick = 0; tick <= 140; ++tick) {
        double time = tick / 10.;
        Score score{partition, 6};
        VisitorPreview preview(score, path, time);
        require(preview.origin == eye(path, time), "camera uses actual route eye");
        auto sample = preview.sample(0, 0, aspect);
        // Independent intersection with the x=0 plane and partition's z bounds.
        auto start = eye(path, time);
        bool blocked = false;
        if (start.x <= 0) {
          double u = -start.x / (exhibit.x - start.x);
          double z = start.z + u * (exhibit.z - start.z);
          blocked = z >= partition - 1.5 && z <= partition + 1.5;
        }
        require(blocked == !visible(score, path, time), "finite segment visibility");
        require(sample.surface == (blocked ? PreviewSurface::Partition :
                                             PreviewSurface::ExhibitMarker),
                "raster center agrees with geometric visibility");
        require(std::isfinite(sample.distance) && sample.distance >= 0,
                "nearest surface is at or in front of eye");
        ++cases;
      }
    }
  }
  VisitorPreview north({}, Path::North, 7), south({}, Path::South, 7);
  require(north.origin != south.origin &&
          north.sample(-.5, 0, aspect).surface == PreviewSurface::Partition &&
          south.sample(-.5, 0, aspect).surface == PreviewSurface::Background,
          "same time gives distinct route perspectives and off-center wall");
  require(north.sample(0, -.8, aspect).surface == PreviewSurface::Floor &&
          north.sample(0, .8, aspect).surface == PreviewSurface::Background,
          "floor below horizon; sky above");
  for (int peak = 2; peak <= 9; ++peak) {
    for (auto path : {Path::North, Path::South}) {
      for (double time : {double(peak - 2), double(peak), double(peak + 4)}) {
        VisitorPreview preview({2, peak}, path, time);
        auto expected = light({2, peak}, time);
        require(preview.intensity == expected, "one shared envelope at selected time");
      }
    }
  }
  auto before = south.sample(0, 0, aspect);
  auto later = VisitorPreview({0, 7}, Path::South, 7).sample(0, 0, aspect);
  require(before.surface == PreviewSurface::ExhibitMarker &&
          later.surface == before.surface && later.color.x > before.color.x &&
          later.color.y > before.color.y && later.distance == before.distance,
          "cue changes marker color without moving the exhibit");
  require(VisitorPreview({1, 6}, Path::North, 7).sample(0, 0, aspect).surface ==
          PreviewSurface::Partition, "partition occludes glyph before exhibit depth");
  auto ended = VisitorPreview({}, Path::South, 12);
  require(ended.origin == eye(Path::South, 10) && ended.intensity == light({}, 12),
          "short route stops moving while shared cue time continues");
  checkCrossings();
  std::printf("PASS: %zu route/time/partition cases, perspective, depth, horizon, cue and endpoint\n", cases);
}
