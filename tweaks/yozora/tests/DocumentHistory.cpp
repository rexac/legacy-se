// SPDX-License-Identifier: GPL-3.0-only
#include "DocumentHistory.h"
#include <cassert>
#include <cstdio>

// Match SubstituteData's validity and size without allocating a large buffer.
struct Sample {
    int id;
    size_t bytes;
    bool isValid() const { return id != 0; }
    const Sample* content() const { return this; }
    size_t size() const { return bytes; }
};

int main()
{
    constexpr auto url = "https://inline.legacy-se.invalid/page";
    yozora_navigation* navigation = nullptr;
    assert(yozora_navigation_create(&navigation) == YOZORA_OK);
    LSDocumentHistory<Sample> history;
    uint64_t token = 0;
    yozora_navigation_snapshot snapshot;
    auto commit = [&] {
        assert(yozora_navigation_commit(navigation, token, url, "", 1) == YOZORA_OK);
        history.commit(token);
        assert(yozora_navigation_read(navigation, &snapshot) == YOZORA_OK);
        assert(history.next == snapshot.current_index + 1);
        assert(history.entries.size() == snapshot.entry_count);
    };
    auto load = [&](int id, size_t bytes = 1) {
        assert(yozora_navigation_begin(navigation, url, &token) == YOZORA_OK);
        if (id) {
            history.pendingToken = token;
            history.pending = Sample { id, bytes };
        }
        commit();
    };
    auto visit = [&](int direction, int expected) {
        auto status = direction ? yozora_navigation_traverse(navigation, direction, &token)
                                : yozora_navigation_reload(navigation, &token);
        assert(status == YOZORA_OK);
        auto result = history.traverse(token, snapshot.current_index + direction);
        if (expected)
            assert(result && result->id == expected);
        else
            assert(!result);
        commit();
    };

    load(1);
    load(2);
    visit(0, 2);
    visit(-1, 1);
    visit(1, 2);
    visit(-1, 1);
    assert(yozora_navigation_traverse(navigation, 1, &token) == YOZORA_OK);
    history.traverse(token, 1);
    assert(yozora_navigation_cancel(navigation, token) == YOZORA_OK);
    assert(yozora_navigation_begin(navigation, url, &token) == YOZORA_OK);
    history.pendingToken = token;
    history.pending = Sample { 99, 10 };
    assert(yozora_navigation_cancel(navigation, token) == YOZORA_OK);
    load(0); // A network load at the same URL replaces the forward branch.
    assert(!snapshot.can_go_forward);
    visit(-1, 1);
    visit(1, 0);
    for (int id = 3; id <= YOZORA_NAVIGATION_ENTRIES + 4; ++id)
        load(id);
    visit(-3, YOZORA_NAVIGATION_ENTRIES + 1);
    visit(3, YOZORA_NAVIGATION_ENTRIES + 4);
    assert(yozora_navigation_traverse(navigation, -YOZORA_NAVIGATION_ENTRIES, &token) == YOZORA_NOT_FOUND);
    for (int i = 1; i < YOZORA_NAVIGATION_ENTRIES; ++i)
        visit(-1, YOZORA_NAVIGATION_ENTRIES + 4 - i);
    assert(!snapshot.can_go_back);
    load(50, documentBudget);
    visit(0, 50);
    assert(history.entries[0] && !history.entries[0]->isValid());
    yozora_navigation_destroy(navigation);
    std::puts("Document history passed");
}
