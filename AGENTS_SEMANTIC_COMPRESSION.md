# Semantic Compression

A coding style for agents and people working in this repository. It is a
practical summary of Casey Muratori's "Semantic Compression" series
(`caseymuratori.com/blog_0015` and the following posts). The goal is code that
is easy to read, easy to change, and cheap to keep alive.

The one sentence version:

> Write the concrete thing first, then remove duplication only after it has
> actually appeared twice. Optimize for total human effort over the life of the
> code, not for how clever the structure looks on day one.

## The mindset

Programming has two parts: what the machine must do, and the clearest way to
express it. Most of the cost is in the second part, and it is paid every time
someone reads, modifies, debugs, or extends the code. A structure is good when
it lowers that total cost.

Treat the code like a dictionary compressor. Look for repeated ideas and give
them one name, one home, and one implementation. Compression here means
*semantic* compression: less duplicated meaning, not fewer characters. Short
code usually follows, but shortness is not the goal.

Measure every decision by total cost. "Clean", "elegant", "extensible",
"SOLID", and "properly abstracted" are not goals. They are guesses about what
might lower total cost. If a concrete tradeoff makes the code worse to read or
change, the guess lost.

## The rules

### 1. Make it work before making it reusable

Write the specific case. Duplicate it if that is what the problem asks for.
Only when a second real instance exists, pull the shared part out. Two real
examples tell you what the shared thing must actually do; one example or zero
examples tell you almost nothing.

Never design the reusable version first. That produces an interface for a
problem you have not met yet.

### 2. Keep the lower levels

When you compress several calls into a higher-level helper, leave the lower
levels in place. The helper is a convenience, not a replacement.

```
draw_button(...)          // raw, full control
layout.push_button(...)   // common row button
layout.bool_button(...)   // toggle a bool
```

Each level must be trivially expressible with the level below it. If a caller
needs something the helper cannot do, they must be able to drop one level
instead of rewriting the whole panel. This is *continuous granularity*. A hole
in the levels is a trap.

### 3. Let objects appear; do not start with them

Start with plain data and plain procedures. When a bundle of data and the
functions that operate on it keep appearing together, make it a struct and give
the operations names. That is what an object is. It should be a result of
compression, not a design ceremony performed before the code exists.

Prefer a mode enum and a `switch` over a base type and one derived type per
mode. The enum is less typing, zero-initializes to a sensible default, can be
copied and serialized, and keeps all the mode behavior in one readable place.
A hierarchy usually ends up rebuilding that enum internally anyway.

### 4. Put related code next to each other

A reader should be able to follow a feature top to bottom in one place. Avoid
splitting one operation across many files or many tiny single-caller functions
just to make the pieces look independent. If a piece is only meaningful as part
of the whole, it belongs with the whole.

Opaque boundaries are fine when there is a real boundary: a public header and a
private implementation, a platform layer, a codec package. Do not add
boundaries where the code actually needs to mix.

### 5. Design the interface by writing the usage first

If you are unsure what a function should look like, type the call sites first:

```
layout.row(3)
layout.bool_button("Tri IDs", &app.show_triangle_ids)
layout.bool_button("Vert IDs", &app.show_vertex_ids)
layout.bool_button("Marks", &app.show_vertex_marks)
```

The right signature usually falls out immediately. This is faster and more
accurate than guessing at an abstraction, and the usage code doubles as a
readability check.

### 6. Prefer flat, explicit code

- Concrete values over indirection.
- A direct `switch` over a dispatch table when both are equally simple.
- A table over a `switch` when the entries need names, parameters, or iteration.
- A named constant over a magic number that appears twice.
- A loop over copy-pasted blocks once the block is stable.
- An early return over nested conditionals.
- `if` over a small state machine if the states are not real.

Leave a slightly ugly direct solution in place when every "cleaner" alternative
adds more machinery than it removes. Ugly but obvious beats elegant but
indirect.

### 7. Zero is the default

Design structs so the zero value is valid and means the normal default. Then

```
app: App
```

is a complete initialization, and new fields do not silently break an old
constructor. Use an explicit `init` for things that cannot be zero (allocations,
handles, paths), not for every field that happens to have a value.

### 8. Names carry the compression

A name should say what the thing means in the problem, not how it is
implemented. Once a concept has a name, use that name everywhere:

```
layout.row_height
layout.at_x
layout.at_y
```

Consistent names are how a reader learns the vocabulary of the codebase. Do not
rename the same idea in every function. Do not use three names for the same
value.

### 9. Comments explain the why and the constraints

State the non-obvious rule, the reason for a fallback, the invariant. Do not
narrate what the next line obviously does. A short comment above a group of
lines is usually better than a comment on every line.

### 10. Refactor by repeated compression, not by redesign

Work in small steps that each leave the program running:

1. Write or keep the concrete code.
2. Notice the repetition.
3. Pull out one shared piece.
4. Re-run the checks.
5. Repeat.

Never combine "move everything around" with "change behavior". If a rewrite is
needed, plan it, then land one small compressed piece at a time.

## Applying it to this repository

### Layout code

Panel layout is the clearest test of this style. It should read like
instructions:

```
layout_panels(app)
// menu
app.menu.rect = {0, 0, window_width, MENU_H}

// viewport gets the space left of the table column
viewport_w = window_width - tables_w - gap
app.viewport.rect = {gap, MENU_H + gap, viewport_w, ...}

// right column, top to bottom
y = MENU_H + gap
app.symbols.rect = {viewport_w + gap, y, tables_w, symbols_h}
y += symbols_h + gap
app.stack.rect = {..., y, ...}
```

One function, one screen, top-to-bottom. A person who wants to move a panel
edits one rectangle. No hidden layout pass, no per-window registry, no layout
recomputed from a dozen unrelated fields.

### Visualizer structure

- One file owns screen layout; one file owns drawing primitives; one file per
  view owns that view's content.
- `App` is plain state. A frame is: input, update, layout, draw.
- The replay/model package stays separate from drawing. The GUI reads it; it
  never reaches back into the GUI.
- Prefer a small `Panel` struct and direct rectangles over a generic window
  system until the simple version actually hurts.
- Keep the low-level drawing helpers. Do not force every new visual through the
  highest-level helper.

### Odin specifics

- Small procedures with explicit types.
- `switch` on enums with all cases handled.
- Struct zero value is meaningful.
- No shadowing, no unused declarations.
- Bounds-check at file/mesh/table boundaries; trust internal indices.
- Keep `-strict-style -vet -vet-style -vet-tabs` clean.

## Review checklist

Before calling a change done, ask:

- Did I write the concrete case before the abstraction?
- Is there a second real use, or am I guessing?
- Can a reader find and change this behavior in one place?
- Can a caller drop one level instead of rewriting?
- Is any indirection here buying more than it costs?
- Would the direct version be shorter and clearer?
- Does the usage code read like the problem?
- Is the zero value still valid?
- Do the checks pass?

If the answer to the last question is no, the change is not done.
