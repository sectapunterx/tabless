#pragma once

#include <algorithm>
#include <cstdio>
#include <string>
#include <vector>

namespace heap::bench {

// Preserve the observed order in CI logs. Sorting a copy of these small
// samples happens outside the measured operation.
inline double reportMedianMs(const std::string& name, std::vector<double> samples) {
  std::printf("[ samples-ms ] %s", name.c_str());
  for(const double sample : samples) {
    std::printf(" %.6f", sample);
  }
  std::printf("\n");
  std::ranges::sort(samples);
  const auto middle = samples.size() / 2;
  const double upper = samples.at(middle);
  return samples.size() % 2 == 0 ? (samples.at(middle - 1) + upper) / 2.0 : upper;
}

}  // namespace heap::bench
