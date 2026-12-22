#include "fixture.hpp"
// The benchmark exercises the same uploaded mesh as the interactive window.
extern "C" int sp_upload_fixture(void *renderer, size_t objects, size_t repeats,
                                 int reverse) {
  return uploadFixture(renderer, objects, repeats, reverse);
}

extern "C" SPView sp_fixture_view() { return defaultView(); }
