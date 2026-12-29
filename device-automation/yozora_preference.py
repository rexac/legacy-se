"""Read and update the Yozora switch for a paired USB device."""

import asyncio
import plistlib
from uuid import uuid4

from device import DEVICE_MEDIA, AfcService, device_script


PREFERENCE_SCRIPT = """\
file="/var/mobile/Library/Preferences/$package.plist"
[ -f "$file" ] && [ ! -L "$file" ] || fail 'Set the Yozora switch once in Settings.'
if [ "$mode" = write ]; then
    umask 077
    temp=$(mktemp "$file.XXXXXX")
    trap 'rm -f "$temp"' EXIT
    cat "$6" > "$temp"
    chown mobile:mobile "$temp"
    chmod 600 "$temp"
    cmp -s "$5" "$file" || fail 'Settings changed during the check.'
    mv -f "$temp" "$file"
fi
cat "$file"
"""


async def set_preference(device, args, enabled):
    async with asyncio.timeout(60):
        original = await device_script(device, args, PREFERENCE_SCRIPT, "read", capture=True)
        settings = plistlib.loads(original)
        if not isinstance(settings, dict) or "Enabled" not in settings:
            raise ValueError("Expected a Yozora switch preference.")
        if settings["Enabled"] != enabled:
            settings["Enabled"] = enabled
            updated = plistlib.dumps(settings, fmt=plistlib.FMT_BINARY)
            async with AfcService(device) as files:
                paths = []
                try:
                    for data in (original, updated):
                        path = f"/.legacy-se-{uuid4().hex}.plist"
                        paths.append(path)
                        await files.set_file_contents(path, data)
                        if await files.get_file_contents(path) != data:
                            raise RuntimeError("Preference transfer mismatch.")
                    result = await device_script(device, args, PREFERENCE_SCRIPT, "write",
                                                 *(DEVICE_MEDIA + path for path in paths), capture=True)
                    if result != updated:
                        raise RuntimeError("Preference readback mismatch.")
                finally:
                    for path in paths:
                        if await files.exists(path):
                            await files.rm_single(path)
