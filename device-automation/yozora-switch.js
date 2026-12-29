// Report only the Yozora label's vertical position in the Settings list.
ObjC.import("Foundation");
ObjC.import("Vision");

function run(args) {
    const request = $.VNRecognizeTextRequest.alloc.init;
    request.recognitionLanguages = $.NSArray.arrayWithObject("en-US");
    request.usesLanguageCorrection = false;
    const url = $.NSURL.fileURLWithPath(args[0]);
    const handler = $.VNImageRequestHandler.alloc.initWithURLOptions(url, $.NSDictionary.dictionary);
    if (!handler.performRequestsError($.NSArray.arrayWithObject(request), null))
        throw Error("Cannot inspect the Settings list");
    for (let i = 0; i < request.results.count; ++i) {
        const result = request.results.objectAtIndex(i);
        const match = result.topCandidates(1);
        if (!match.count || ObjC.unwrap(match.firstObject.string) !== "Yozora") continue;
        const box = result.boundingBox;
        if (box.origin.x < 0.12 && box.size.width < 0.28)
            return Math.round(1136 * (1 - box.origin.y - box.size.height / 2));
    }
    return 0;
}
