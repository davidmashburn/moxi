#pragma once
#include "../../native/desktop_window.h" // Shared Moxi window and drawing ABI.
#include "preview.hpp"
#include <array>
#include <cstdint>
#include <format>
#include <string>
#include <vector>

namespace exhibition {
struct Point {
  double x, y;
};
struct Color {
  float r, g, b;
};
struct Scene {
  Color ink{.12, .12, .13}, teal{0, .50, .52}, gold{.91, .45, .08},
      separator{.74, .74, .76}, indigo{.34, .32, .79}, red{.88, .20, .20};
  Color background{.94, .94, .95};
  explicit Scene(bool dark) {
    if (dark) {
      background = {.12, .12, .12};
      ink = {.94, .94, .94};
      teal = {.12, .77, .80};
      gold = {1, .58, .13};
      separator = {.40, .40, .42};
      indigo = {.42, .42, 1};
    }
  }
  void label(const std::string &text, double x, double y, double size) {
    label(text, x, y, size, ink);
  }
  void label(std::string const &text, double x, double y, double size,
             Color color) {
    moxi_window_add_custom_text(text.c_str(), x, y, 600, size * 1.5, color.r,
                                color.g, color.b, 1, size);
  }
  inline void line(Point a, Point b, Color color, double width = 1) {
    moxi_window_add_custom_line(a.x, a.y, b.x, b.y, color.r, color.g, color.b,
                                1, width);
  }
  inline void rect(double x, double y, double w, double h, Color color) {
    moxi_window_add_custom_rect(x, y, w, h, color.r, color.g, color.b, 1, 0, 0,
                                0, 0, 0);
  }
  inline void dot(Point p, double radius, Color color) {
    moxi_window_add_custom_circle(p.x, p.y, radius, color.r, color.g, color.b,
                                  1, 0, 0, 0, 0, 0);
  }
  static Point screen(Vec3 point) {
    Camera camera;
    camera.projection = Projection::Orthographic;
    camera.distance = 10;
    camera.yaw = -.38;
    camera.pitch = .69;
    auto projected = project(point, camera, {10, 40, 500, 310, 1});
    return {projected.x, projected.y};
  }
  inline void partition(Score score) {
    auto vertices = corners(score);
    std::array<Point, 4> points;
    std::transform(vertices.begin(), vertices.end(), points.begin(), screen);
    for (int y = 0; y < 350; ++y) {
      double left = 1e6, right = -1e6;
      for (size_t i = 0; i < points.size(); ++i) {
        auto a = points[i], b = points[(i + 1) % points.size()];
        double scan = y + .5;
        if ((a.y <= scan && scan < b.y) || (b.y <= scan && scan < a.y)) {
          double x = a.x + (b.x - a.x) * (scan - a.y) / (b.y - a.y);
          left = std::min(left, x);
          right = std::max(right, x);
        }
      }
      if (right > left)
        rect(left, y, right - left, 1, indigo);
    }
  }
  inline void visitorView(const StudioSession &s, Path route, int y,
                          double scale) {
    constexpr int x = 524, w = 328, h = 101;
    VisitorPreview preview(s.score, route, s.time);
    int width = std::max(1, int(std::lround(w * scale))),
        height = std::max(1, int(std::lround(h * scale)));
    std::vector<uint8_t> pixels(size_t(width) * height * 4);
    auto edge = route == s.route ? teal : separator;
    for (int j = 0; j < height; ++j)
      for (int i = 0; i < width; ++i) {
        auto c = preview
                     .sample(2 * (i + .5) / width - 1,
                             1 - 2 * (j + .5) / height, double(w) / h)
                     .color;
        double dx = std::abs((i + .5) / scale - w * .5),
               dy = std::abs((j + .5) / scale - h * .5);
        if ((dx < .6 && dy >= 5 && dy < 9) || (dy < .6 && dx >= 5 && dx < 9))
          c = {.27, .27, .27};
        double border = scale * (route == s.route ? 2 : 1);
        if (std::min({i, j, width - i - 1, height - j - 1}) < border)
          c = {edge.r, edge.g, edge.b};
        size_t k = 4 * (size_t(j) * width + i);
        pixels[k] = std::lround(255 * c.x);
        pixels[k + 1] = std::lround(255 * c.y);
        pixels[k + 2] = std::lround(255 * c.z);
        pixels[k + 3] = 255;
      }
    moxi_window_add_custom_bitmap(pixels.data(), pixels.size(), width, height,
                                  x, y, w, h, 1);
    label(std::format("{} · {:.1f} s{} · center {}",
                      route == Path::North ? "North" : "South",
                      std::min(s.time, double(duration(route))),
                      s.time > duration(route) ? " · ended" : "",
                      visible(s.score, route, s.time) ? "clear" : "occluded"),
          x, y - 21, 13);
  }
  inline void paint(const StudioSession &s, const std::string &message,
                    const std::string &position, double scale) {
    moxi_window_begin_frame();
    moxi_window_set_surface(background.r, background.g, background.b, 1);
    moxi_window_ordered_paint_begin();
    moxi_window_begin_custom_paint();
    label("Partition study", 24, 16, 26);
    label("Exhibition floor   /   metres", 24, 53, 14);
    for (int x = -4; x <= 4; ++x)
      line(screen({double(x), 0, -3}), screen({double(x), 0, 3}), separator);
    for (int z = -3; z <= 3; ++z)
      line(screen({-4, 0, double(z)}), screen({4, 0, double(z)}), separator);
    for (auto route : {Path::North, Path::South}) {
      auto a = eye(route, 0), b = eye(route, duration(route));
      a.y = b.y = 0;
      auto start = screen(a);
      auto color = route == s.route ? teal : separator;
      line(start, screen(b), color, 3);
      label(route == Path::North ? "N" : "S", start.x - 16, start.y - 10, 13,
            color);
    }
    moxi_window_ordered_custom_slice();
    partition(s.score);
    auto visitor = screen(eye(s.route, s.time)), target = screen(exhibit);
    bool clear = visible(s.score, s.route, s.time);
    double intensity = light(s.score, s.time);
    line(visitor, target, clear ? teal : red, 2);
    auto foot = eye(s.route, s.time);
    foot.y = 0;
    line(visitor, screen(foot), ink, 1.5);
    dot(target, 11,
        {float(.4 + .6 * intensity), float(.24 + .36 * intensity), .08f});
    dot(visitor, 6, ink);
    label("Exhibit", target.x + 15, target.y - 10, 13);
    label(clear ? "Sightline clear" : "Partition blocks sightline", 24, 325,
          16);
    label("Visitor-eye preview", 524, 16, 22);
    label("Stylized · fixed aim at exhibit center", 524, 48, 12);
    label("Cue shades marker only · not photometric", 524, 66, 12);
    visitorView(s, Path::North, 110, scale);
    visitorView(s, Path::South, 242, scale);
    label("Reveal score", 870, 16, 26);
    label("Cue intensity  /  0–100%", 870, 64, 14);
    constexpr double left = 884, step = 24, baseline = 180;
    line({left, baseline}, {left + 14 * step, baseline}, ink);
    for (int i = 0; i < 14; ++i)
      line({left + i * step, baseline - 72 * light(s.score, i)},
           {left + (i + 1) * step, baseline - 72 * light(s.score, i + 1)}, gold,
           3);
    for (auto route : {Path::North, Path::South}) {
      double y = route == Path::North ? 240 : 284;
      label(route == Path::North ? "North · 14 s" : "South · 10 s", left,
            y - 25, 14);
      for (const auto &span : visibilitySpans(s.score, route))
        rect(left + span.begin * step, y - 4,
             (span.end - span.begin) * step, 8,
             span.clear ? teal : separator);
    }
    double timeX = left + step * s.time;
    line({timeX, 92}, {timeX, 295}, ink);
    label("Gray  blocked      Teal  visible      /      seconds", left, 303,
          13);
    label(std::format("Peak {} s   ·   Light {:.0f}%", s.score.peak,
                      100 * intensity),
          left, 329, 16);
    label(std::format("{}   {:.1f} s", s.route == Path::North ? "N" : "S",
                      s.time),
          24, 428, 15);
    label(std::format("Partition {:+d} m   ·   {} edits    {}",
                      s.score.partition, s.history.size(), message),
          24, 540, 15);
    label(position, 630, 572, 14);
    moxi_window_ordered_custom_slice();
    moxi_window_end_frame();
  }
};
} // namespace exhibition
