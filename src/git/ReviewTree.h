#pragma once

#include <QString>

#include <atomic>
#include <memory>

namespace heap::git {

// Inputs are pinned when the user asks for an inspection. The mutating step
// takes the plan back unchanged, after explicit confirmation in the UI.
struct ReviewTree {
  QString repo;
  QString parent;
  QString url;
  QString head;
  QString address;
  QString dataDir;
  QString destination;
  QString remote;
  QString error;
  bool fetch = false;
  bool exists = false;
  bool dirty = false;
};

enum class TreeAction { Inspect, Create, Remove };
ReviewTree reviewTree(ReviewTree input, TreeAction action, const std::shared_ptr<std::atomic_bool>& cancelled = {});

}  // namespace heap::git
