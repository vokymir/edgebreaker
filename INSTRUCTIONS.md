# Current visualizer instructions 

- change the "Distort vertices" to look the same as the other "buttons" in the
  "menu".
- commit that. then go read casey muratoris blog post on semantic compression 
  https://caseymuratori.com/blog_0015 and the next few on the topic and then
  write a simple AGENTS_SEMANTIC_COMPRESSION.md file which describes the coding
  style to an agent/person. So then, the reader of that .md should be easily
  able to pick up that coding style (the thinking about problems, compression,
  etc.) which prioritizes readability and simplicity.
- commit that. then go & rewrite the whole ebk_vis package to adhere to those
  principles. that is because I want to be able to edit something, but you made
  it so obfuscated that I cannot even change the layout of panels easily. This
  will be a big change so plan it first (save roadmap), commit that and then
  always just do one thing, update roadmap (check) and commit. Do the rewrite in
  another package (ebk_vis_rewrite) so you can anytime test the new package
  against the old one. The old one contains some weird quirks so if the new one
  by default doesn't have them, that's very good.
