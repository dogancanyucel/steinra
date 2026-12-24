-- Drives Steinra's menu bar preview through System Events (T74, 2026-11-22), so the agent can see a state that needs
-- clicks. Run outside the sandbox: osascript scripts/preview.applescript open "help:idle apps" close-optimize
-- Steps, in order:
--   open            click Steinra's menu bar item (opens the preview, or closes it when it is open)
--   show            open it unless it stands open already: a script's first step (2026-12-25: three live trials closed it with their first "open" and saw nothing)
--   help:<text>     click the first button whose tooltip contains <text> — buttons are found by tooltip because
--                   their AX description is only "button", and a position shifts when a row comes or goes (a click
--                   by position once flipped the owner's Disk chip)
--   close-optimize  click Optimize's x: the first button without a tooltip after the "in the menu bar" chips
-- Prints the preview window's height after each step.
on run argv
	tell application "System Events" to tell process "Steinra"
		set out to ""
		repeat with stepText in argv
			set stepText to stepText as text
			if stepText is "open" or stepText is "show" then
				if stepText is "open" or my previewIndex() is 0 then
					click menu bar item 1 of menu bar 2
					delay 1.5
				end if
			else
				set idx to my previewIndex()
				if idx is 0 then return out & stepText & ": no preview window open" & linefeed
				set c to entire contents of window idx
				set afterChips to false
				set clicked to false
				repeat with e in c
					-- An element read before a redraw can be gone by the time it is looked at (the stats rows change
					-- every sample): it is skipped, not fatal (2026-12-06: "Can't make class of item 13" stopped a click
					-- on a bottom-row button).
					set k to ""
					try
						set k to (class of e as text)
					end try
					if k is "button" then
						set h to ""
						try
							set h to (help of e) as text
						end try
						if h is "missing value" then set h to ""
						if stepText starts with "help:" and h contains (text 6 thru -1 of stepText) then
							click e
							set clicked to true
							exit repeat
						else if stepText is "close-optimize" then
							if h contains "menu bar" then
								set afterChips to true
							else if afterChips and h is "" then
								click e
								set clicked to true
								exit repeat
							end if
						end if
					end if
				end repeat
				if not clicked then return out & stepText & ": no such button" & linefeed
				delay 2
			end if
			set idx to my previewIndex()
			if idx is 0 then
				set out to out & stepText & " -> closed" & linefeed
			else
				set out to out & stepText & " -> " & (item 2 of (get size of window idx)) & " pt" & linefeed
			end if
		end repeat
		return out
	end tell
end run

-- The preview is the 280 pt wide window (MenuPanel.width).
on previewIndex()
	tell application "System Events" to tell process "Steinra"
		repeat with i from 1 to (count of windows)
			if (item 1 of (get size of window i)) < 300 then return i
		end repeat
	end tell
	return 0
end previewIndex
