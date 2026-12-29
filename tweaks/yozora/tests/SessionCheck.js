// SPDX-License-Identifier: GPL-3.0-only
// Run inside each WK page. Report only the outcome for the per-run marker.
(function (key, marker, write) {
    function probe(read, save, clear, pageOnly) {
        var stage = 'read';
        try {
            var before = read();
            if (write === 'peer') {
                if (pageOnly) return before === null ? 'ok' : 'shared';
                return before === marker ? 'ok' : 'missing';
            }
            if (write) {
                if (before !== null) return 'shared';
                stage = 'write';
                save();
                return read() === marker ? 'ok' : 'missing';
            }
            stage = 'clear';
            clear();
            if (read() !== null) return 'retained';
            if (before === null) return 'absent';
            return before === marker ? 'ok' : 'changed';
        } catch (error) {
            if (error.name === 'QuotaExceededError' || error.code === 22) return 'quota';
            if (error.name === 'SecurityError') return 'denied';
            return stage + ' error';
        }
    }

    function storage(name) {
        return probe(function () { return window[name].getItem(key); },
                     function () { window[name].setItem(key, marker); },
                     function () { window[name].removeItem(key); }, name === 'sessionStorage');
    }

    function cookie() {
        var found = document.cookie.split(/;\s*/).filter(function (part) {
            return part.indexOf(key + '=') === 0;
        });
        if (!found.length) return null;
        return found.length === 1 ? found[0].substring(key.length + 1) : 'duplicate';
    }

    var result = probe(cookie,
        function () { document.cookie = key + '=' + marker + ';path=/;max-age=60'; },
        function () { document.cookie = key + '=;path=/;max-age=0'; });
    var values = [result, storage('localStorage'), storage('sessionStorage')];
    // All pages use the same origin and database name. Wait for commit before
    // the next page tries to read a peer's marker.
    window[key] = null;
    function finish(status) {
        if (window[key] === null) window[key] = values.concat(status);
    }
    try {
        var open = indexedDB.open(key, 1);
        open.onupgradeneeded = function () { open.result.createObjectStore('markers'); };
        open.onerror = function () { finish('open error'); };
        open.onblocked = function () { finish('blocked'); };
        open.onsuccess = function () {
            var db = open.result;
            var status = 'missing';
            var tx = db.transaction('markers', write === true ? 'readwrite' : 'readonly');
            var store = tx.objectStore('markers');
            var read = store.get('owner');
            read.onsuccess = function () {
                if (write === true) {
                    if (read.result !== undefined) {
                        status = 'shared';
                        return;
                    }
                    store.add(marker, 'owner');
                    status = 'ok';
                } else if (read.result !== undefined) {
                    status = read.result === marker ? 'ok' : 'changed';
                }
            };
            tx.onabort = function () {
                db.close();
                finish('aborted');
            };
            tx.oncomplete = function () {
                db.close();
                if (write || status !== 'ok') return finish(status);
                var remove = indexedDB.deleteDatabase(key);
                remove.onsuccess = function () { finish(status); };
                remove.onerror = remove.onblocked = function () { finish('retained'); };
            };
        };
    } catch (error) {
        finish('unavailable');
    }
})
