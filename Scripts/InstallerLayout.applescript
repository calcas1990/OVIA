on run argv
    set rootPath to item 1 of argv
    set rootFolder to POSIX file rootPath as alias
    set paper to POSIX file (rootPath & "/.background/OVIA.tiff") as alias
    tell application "Finder"
        set win to make new Finder window to rootFolder
        try
            set current view of win to icon view
            set toolbar visible of win to false
            set opts to icon view options of win
            set arrangement of opts to not arranged
            set icon size of opts to 104
            set text size of opts to 13
            set background picture of opts to paper
            set position of item "OVIA.app" of rootFolder to {194, 226}
            set position of item "Applications" of rootFolder to {526, 226}
            delay 1
            set bounds of win to {180, 140, 900, 688}
            delay 0.7
            log (get bounds of win)
            close win
        on error msg number num
            try
                close win
            end try
            error msg number num
        end try
    end tell
end run
