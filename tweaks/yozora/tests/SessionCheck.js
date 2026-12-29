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
    return [result, storage('localStorage'), storage('sessionStorage')];
})
