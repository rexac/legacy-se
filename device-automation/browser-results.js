// Read only named SE Browser screenshots. Report checks without printing OCR text.
ObjC.import("Foundation");
ObjC.import("Vision");

function readScreen(path) {
    const request = $.VNRecognizeTextRequest.alloc.init;
    request.recognitionLanguages = $.NSArray.arrayWithObject("en-US");
    request.usesLanguageCorrection = false;
    const url = $.NSURL.fileURLWithPath(path);
    const handler = $.VNImageRequestHandler.alloc.initWithURLOptions(url, $.NSDictionary.dictionary);
    if (!handler.performRequestsError($.NSArray.arrayWithObject(request), null))
        throw Error("Could not read a test screenshot");
    const words = [];
    for (let i = 0; i < request.results.count; ++i) {
        const match = request.results.objectAtIndex(i).topCandidates(1);
        if (match.count) words.push(ObjC.unwrap(match.firstObject.string));
    }
    // Vision sometimes reads the capital I in the test's BigInt label as a lowercase L.
    return words.join(" ").replace(/\bBiglnt\b/g, "BigInt")
        .toLowerCase().replace(/[^a-z0-9]+/g, " ").trim();
}

function checkSafari(path, stage, system) {
    const text = readScreen(path);
    const expected = {
        page: ["localhost", "return to app", system ? "legacy js" : "bigint"],
        closed: ["safari closed", "load ok"],
        returned: ["safari return ok", "load ok"]
    }[stage];
    if (!expected) throw Error("Unexpected Safari stage");
    const missing = expected.filter(function(label) { return !text.includes(label); });
    if (missing.length) throw Error("Safari " + stage + " missing " + missing.join(", "));
    return "Safari " + stage + " OK";
}

function loginLabels(tab, system, post) {
    const labels = [system ? "system" : "yozora", post ? "post ok" : "cookie ok",
        "policy ok", "start", "finish", system ? "legacy js" : "bigint"];
    if (tab === "wk") labels.push("302", "commit");
    return labels;
}

function storeLabels(engine) {
    return ["stores isolated", "indexeddb", "regular " + engine,
        "private a " + engine, "private b " + engine, "peer a " + engine];
}

function run(args) {
    if (["--editing", "--post", "--stores", "--documents", "--uninstall"].includes(args[1])) {
        const text = readScreen(args[0]);
        const expected = {
            "--editing": ["edit menus ok", "both fields ok"],
            "--post": loginLabels(args[2], false, true),
            "--stores": storeLabels("yozora"),
            "--documents": ["encoding ok", "plain text ok", "reload ok", "back ok",
                "forward ok", "branch ok", "documents ok"],
            "--uninstall": args[2] === "before"
                ? ["first yozora", "first modern", "second yozora", "second modern"]
                : ["first system", "first legacy", "second system", "second legacy"]
        }[args[1]];
        const missing = expected.filter(label => !text.includes(label));
        if (missing.length) throw Error(args[1] + " missing " + missing.join(", "));
        return args[1] + " OK";
    }
    if (args[1] === "--safari") return checkSafari(args[0], args[2], args[3] === "--system");
    const system = args[1] === "--system";
    if (args.length !== (system ? 2 : 1))
        throw Error("Pass a browser.py screenshot directory and optionally --system");
    const engine = system ? "system" : "yozora";
    const script = system ? "legacy js" : "bigint";
    const failed = [];
    function inspect(name, expected) {
        const text = readScreen(args[0] + "/" + name + ".png");
        const missing = expected.filter(function(label) { return !text.includes(label); });
        if (missing.length) failed.push(name + " missing " + missing.join(", "));
        else console.log(name + " OK");
        return text;
    }
    for (const tab of ["wk", "ui"]) {
        inspect(tab, [engine, "loaded", "js ok", script]);
        const interaction = [engine, "loaded", "js ok", script, "tapped"];
        if (!system) interaction.push("second", "file ok", "popup ok");
        inspect(tab + "-interaction", interaction);
        const base = system && tab === "ui" ? "applewebdata" : "about blank";
        for (const format of ["html", "data"])
            inspect(tab + "-" + format, [engine, "js ok", base, script]);
        inspect(tab + "-file", ["system", "loaded", "browser"]);
        const login = loginLabels(tab, system, false);
        inspect(tab + "-login", login);
        if (!system) {
            inspect(tab + "-return", login.concat("app return ok"));
            inspect(tab + "-post", loginLabels(tab, system, true));
        }
    }
    inspect("bridge", ["frame origins ok", script]);
    inspect("after-bridge", [engine, "js ok", "about blank", script]);
    inspect("private", [engine, "loaded", "js ok", script, "stores"]);
    inspect("https", [engine, "loaded", "documentation"]);
    const stores = inspect("stores", storeLabels(engine));
    if (stores.includes("quota")) console.log("stores reported a storage quota restriction");
    if (failed.length) throw Error("Review screenshots: " + failed.join("; "));
    return "All expected page labels found.";
}
