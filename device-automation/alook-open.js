// Locate an Alook control in the expected sheet.
ObjC.import("Foundation");
ObjC.import("Vision");

function run(args) {
    const request = $.VNRecognizeTextRequest.alloc.init;
    request.recognitionLanguages = $.NSArray.arrayWithArray(["zh-Hans", "en-US"]);
    const url = $.NSURL.fileURLWithPath(args[0]);
    const handler = $.VNImageRequestHandler.alloc.initWithURLOptions(url, $.NSDictionary.dictionary);
    if (!handler.performRequestsError($.NSArray.arrayWithObject(request), null))
        throw Error("Cannot inspect the Alook prompt");
    const title = [];
    const refreshLabels = new Set();
    let refresh;
    let open, cancel;
    for (let i = 0; i < request.results.count; ++i) {
        const result = request.results.objectAtIndex(i);
        const match = result.topCandidates(1);
        if (!match.count) continue;
        const box = result.boundingBox;
        const x = box.origin.x + box.size.width / 2;
        const y = 1 - box.origin.y - box.size.height / 2;
        const text = ObjC.unwrap(match.firstObject.string).toLowerCase().replace(/[^a-z一-龥]/g, "");
        if (args[1] === "refresh") {
            if (y > 0.61 && y < 0.69 && /^(下载管理|downloads|夜间模式|nightmode)$/.test(text))
                refreshLabels.add(text);
            if (x > 0.29 && x < 0.47 && y > 0.78 && y < 0.84 && /^(刷新|refresh|reload)$/.test(text))
                refresh = [x, y - 0.065];
            continue;
        }
        if (y > 0.35 && y < 0.53) title.push(text);
        if (y < 0.53 || y > 0.68 || Math.abs(Math.abs(x - 0.5) - 0.21) > 0.06) continue;
        if (text === "打开" || text === "open") open = [x, y];
        if (text === "取消" || text === "cancel") cancel = [x, y];
    }
    if (args[1] === "refresh") return JSON.stringify(refreshLabels.size === 2 && refresh ? refresh : []);
    if (!/^sebrowser(想要打开|wouldliketoopen|wantstoopen)alook$/.test(title.join("")) ||
        !open || !cancel || Math.abs(open[1] - cancel[1]) > 0.015 || Math.abs(open[0] - cancel[0]) < 0.35)
        return "[]";
    return JSON.stringify(open);
}
