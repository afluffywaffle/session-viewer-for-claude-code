-- Brings the Terminal window that owns a tty (e.g. /dev/ttys003) to the front.
on run argv
	set wanted to item 1 of argv
	tell application "Terminal"
		repeat with w in windows
			try
				repeat with t in tabs of w
					if tty of t is wanted then
						if miniaturized of w then set miniaturized of w to false
						set selected of t to true
						set index of w to 1
						activate
						return
					end if
				end repeat
			end try
		end repeat
	end tell
end run
