on run argv
    set rootFolder to POSIX file (item 1 of argv) as alias
    tell application "Finder"
        open rootFolder
        delay 1
        set win to container window of rootFolder
        try
            set frame to bounds of win
            log frame
            log (get pathbar visible of win)
            log (get statusbar visible of win)
            log (get current view of win)
            log (get position of item "OVIA.app" of rootFolder)
            log (get position of item "Applications" of rootFolder)
            log (get icon size of icon view options of win)
            if current view of win is not icon view then error "Expected icon view"
            if (item 3 of frame) - (item 1 of frame) is not 720 then error "Incorrect width"
            if (item 4 of frame) - (item 2 of frame) is not 548 then error "Incorrect height"
            if (position of item "OVIA.app" of rootFolder) is not {194, 226} then error "Incorrect app position"
            if (position of item "Applications" of rootFolder) is not {526, 226} then error "Incorrect folder position"
            if (icon size of icon view options of win) is not 104 then error "Incorrect icon size"
            if (count argv) > 1 then
                set winID to id of win
                try
                    my captureWindow("/usr/sbin/screencapture -x -o -l " & winID & " " & quoted form of (item 2 of argv))
                on error errMsg
                    log "capture skipped: " & errMsg
                end try
            end if
            close win
        on error msg number num
            try
                close win
            end try
            error msg number num
        end try
    end tell
end run

on captureWindow(cmd)
    do shell script cmd
end captureWindow
