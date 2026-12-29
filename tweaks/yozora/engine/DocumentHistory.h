// SPDX-License-Identifier: GPL-3.0-only
#pragma once
#include "yozora_navigation.h"
#include <optional>
#include <utility>
#include <vector>

// Yozora stores URLs in its back/forward list. An app can supply several
// different documents at one URL, including about:blank. Keep WebCore's
// reference-counted buffers in the corresponding slots, updating only on commit.
static constexpr size_t documentBudget = 96u << 20;

template<typename Data>
struct LSDocumentHistory {
    using Document = std::optional<Data>;
    std::vector<Document> entries;
    size_t next { 0 };
    uint64_t pendingToken { 0 };
    Document pending;
    uint64_t traversalToken { 0 };
    size_t target { 0 };

    Document traverse(uint64_t token, size_t index)
    {
        pending.reset();
        traversalToken = token;
        target = index;
        return index < entries.size() ? entries[index] : std::nullopt;
    }

    void commit(uint64_t token)
    {
        if (token == traversalToken) {
            next = target + 1;
            return;
        }
        entries.resize(next);
        if (entries.size() == YOZORA_NAVIGATION_ENTRIES)
            entries.erase(entries.begin());
        entries.push_back(token == pendingToken ? std::move(pending) : std::nullopt);
        pending.reset();
        next = entries.size();

        // An evicted document keeps its slot. Fetching the base URL would
        // silently replace the app's content with an unrelated network page.
        size_t remaining = documentBudget;
        for (auto it = entries.rbegin(); it != entries.rend(); ++it) {
            if (!*it || !(*it)->isValid())
                continue;
            size_t length = (*it)->content()->size();
            if (length <= remaining)
                remaining -= length;
            else
                it->emplace();
        }
    }
};
