#ifndef RUNNER_MODAL_TRACKER_H_
#define RUNNER_MODAL_TRACKER_H_

#include <map>
#include <set>
#include <vector>

// Tracks open modal dialogs per owner handle (13 S52a): prevents stale counts, HWND reuse hazards,
// double-counting on re-attach, and owner cycles.
template <typename Handle>
class ModalTracker {
 public:
  struct ReleaseResult {
    Handle reenable = Handle{};
  };

  // Attaches modal [child] to [owner]. Returns true if [child] is now attached to [owner] and [owner]
  // should be disabled. If [child] was previously attached to a different owner whose last dialog it was,
  // [*released_prev] is set to that previous owner so the caller can re-enable it.
  bool Attach(Handle child, Handle owner, Handle* released_prev = nullptr) {
    if (released_prev != nullptr) {
      *released_prev = Handle{};
    }
    if (child == Handle{} || owner == Handle{} || child == owner) {
      return false;
    }
    // Reject if already attached to the same owner (no double count).
    auto existing = child_owner_.find(child);
    if (existing != child_owner_.end() && existing->second == owner) {
      return false;
    }
    // Reject cycles: walk ancestor owners starting from [owner].
    Handle cur = owner;
    for (size_t hops = 0; hops <= child_owner_.size(); ++hops) {
      auto it = child_owner_.find(cur);
      if (it == child_owner_.end()) {
        break;
      }
      cur = it->second;
      if (cur == child) {
        return false;
      }
    }
    // Release any previous owner first so its count never leaks.
    if (existing != child_owner_.end()) {
      auto prev = Release(child);
      if (released_prev != nullptr) {
        *released_prev = prev.reenable;
      }
    }
    child_owner_[child] = owner;
    owner_children_[owner].insert(child);
    return true;
  }

  // Releases [child] from its owner. Returns the owner handle to re-enable if it was the last dialog.
  ReleaseResult Release(Handle child) {
    ReleaseResult res;
    auto it = child_owner_.find(child);
    if (it == child_owner_.end()) {
      return res;
    }
    Handle o = it->second;
    child_owner_.erase(it);
    auto oit = owner_children_.find(o);
    if (oit == owner_children_.end()) {
      return res;
    }
    oit->second.erase(child);
    if (oit->second.empty()) {
      owner_children_.erase(oit);
      res.reenable = o;
    }
    return res;
  }

  // Called when [owner] is destroyed: removes its entry and detaches every child dialog pointing to it
  // so closing those dialogs later can never touch a reused HWND. Returns the detached child handles.
  std::vector<Handle> OwnerDestroyed(Handle owner) {
    std::vector<Handle> detached;
    auto oit = owner_children_.find(owner);
    if (oit == owner_children_.end()) {
      return detached;
    }
    detached.assign(oit->second.begin(), oit->second.end());
    for (Handle child : detached) {
      child_owner_.erase(child);
    }
    owner_children_.erase(oit);
    return detached;
  }

  Handle OwnerOf(Handle child) const {
    auto it = child_owner_.find(child);
    return it == child_owner_.end() ? Handle{} : it->second;
  }

  int CountFor(Handle owner) const {
    auto it = owner_children_.find(owner);
    return it == owner_children_.end() ? 0 : static_cast<int>(it->second.size());
  }

  size_t TrackedOwners() const { return owner_children_.size(); }

 private:
  std::map<Handle, Handle> child_owner_;
  std::map<Handle, std::set<Handle>> owner_children_;
};

#endif  // RUNNER_MODAL_TRACKER_H_
