-- Only replace PILOT_BUNDLE with a known bundle ID from browsers.py.
tell application id "PILOT_BUNDLE"
    if not running then error "Browser closed"
    set resultText to ""
    repeat with w in windows
        if mode of w is "normal" then
            set tabIDs to id of every tab of w
            set AppleScript's text item delimiters to ","
            set resultText to resultText & (id of w as text) & "|" & (active tab index of w as text) & "|" & (tabIDs as text) & linefeed
        end if
    end repeat
    return resultText
end tell
