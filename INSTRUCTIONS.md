# Current visualizer instructions 

- good, what is wrong:
    1. the "reset layout" button in menu does nothing - remove it.
    2. in compression, both the T and V labels for unknown have "?XYZ" where xyz
       are numbers so eg id 16 turns into ?6 - obviously bad, should be only ?
    3. V positions should be centered horizontally around the point
    4. the hovered triangle should be gray
    5. the playback panel should be vertically shorter - to only accomodate what
       is needed
    6. in both decompression the vert ID button should only show already visible vertices
    7. the bottom of the viewport window which live-shows info about what is
       hovered should additionally show corner id and vertex position
    8. completely drop the free camera - just let it be orbit (remove the toggle
       buttom from menu also)
    9. in all informative panels (temporary, received, saved) drop the first
       line under the window title - its usually redundant - but add the
       interesting info into title. for example: "symbols 11/24", "vertices 0/21", "components 4", "topology 2", "stack 3", "glues 0", "holes 5", you know what to do
    10. add button in both menu and in settings screen (bottom right there) which just
        says "Help" and on click opens a panel with a bunch of help info -
        Prepare a place for me in code where I would add this info and just do
        some placeholder for now
    11. the menu grey stripe - get rid of it, it makes worse readability. also
        in settings screen the "compression", "wrap & zip", "spirale reversi"
        those also have grey stripe and so get rid of it
    
