Output assets/demo.gif

Set Shell bash
Set FontFamily "JetBrainsMono Nerd Font, JetBrains Mono, monospace"
Set FontSize 14
Set Width 800
Set Height 480
Set Padding 20
Set TypingSpeed 80ms
Set Theme "TokyoNight"
Set Framerate 30

# Random colors, a new ripple about every half second
Type "./ripples.sh --interval 0.5"
Sleep 300ms
Enter
Sleep 7s
Type "q"
Sleep 500ms

# One color, ripples cancel where they meet
Type "./ripples.sh --cancel --color cyan --interval 0.3"
Sleep 300ms
Enter
Sleep 7s
Type "q"
Sleep 1s

# Many ripple colors and mixing
Type "./ripples.sh --mix --interval 0.5"
Sleep 300ms
Enter
Sleep 7s
Type "q"
Sleep 1s
