// Return only the vertical position of the requested settings row.
ObjC.import("Foundation");
ObjC.import("Vision");

function run(args) {
    const request = $.VNRecognizeTextRequest.alloc.init;
    request.recognitionLanguages = $.NSArray.arrayWithArray(["zh-Hans", "en-US"]);
    request.usesLanguageCorrection = false;
    const url = $.NSURL.fileURLWithPath(args[0]);
    const handler = $.VNImageRequestHandler.alloc.initWithURLOptions(url, $.NSDictionary.dictionary);
    if (!handler.performRequestsError($.NSArray.arrayWithObject(request), null))
        throw Error("Cannot inspect the Settings list");
    for (let i = 0; i < request.results.count; ++i) {
        const result = request.results.objectAtIndex(i);
        const match = result.topCandidates(1);
        if (!match.count) continue;
        const label = ObjC.unwrap(match.firstObject.string).replace(/\s/g, "");
        const targets = {
            entry: ["Yozora"], group: ["插件设置", "Tweaks"],
            Enabled: ["启用Yozora"], JIT: ["启用JIT"]
        }[args[1]];
        if (!targets.includes(label)) continue;
        const box = result.boundingBox;
        if (box.origin.x < 0.24 && box.size.width < 0.45)
            return Math.round(1136 * (1 - box.origin.y - box.size.height / 2));
    }
    return 0;
}
