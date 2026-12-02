Implement an Edgebreaker mesh compression visualizer with a clean, horizontally oriented 2D canvas.

### Overall layout

Use a white background and organize the visualization into three main regions:

- **History:** positioned in the upper-left corner.
- **Mesh:** centered, occupying most of the available space.
- **Stack:** positioned on the right side of the mesh.

The canvas should scale responsively while preserving the relative positions and proportions of the elements.

### Mesh rendering

Render a triangular mesh using explicit vertex coordinates and edge connections.

Each vertex must:
- Be represented by a small black circle.
- Have a numeric label positioned close to it.
- Maintain its position when the visualization updates.

Each edge must:
- Connect two vertices.
- Be rendered as a straight line.
- Have configurable color, thickness and line style.

Use the following default styles:
- Mesh boundary edges: thick black lines.
- Internal triangulation edges: thin gray lines.
- Normal vertices: small black circles.
- Vertex labels: black text.

The mesh should support irregular polygonal shapes and disconnected components.

### Algorithm highlighting

Support highlighting individual triangles and edges independently.

A highlighted triangle should have a yellow fill, while retaining visible vertex markers and labels.

A highlighted edge should be rendered in bright magenta with increased thickness.

Also support dashed magenta edges to distinguish special algorithm states.

The highlighted elements must be configurable independently so that multiple algorithm states can be represented simultaneously.

### History panel

Position a horizontal compression history indicator in the upper-left corner.

Display the sequence of Edgebreaker symbols (C, L, R, S, etc.) as text.

Highlight the currently active symbol using a yellow background. Previous symbols should remain unhighlighted.

### Stack panel

Position a vertical stack on the right side of the canvas.

Display it as a rectangular container divided into horizontal cells.

- Empty cells have a white background.
- Occupied cells have a light magenta background.
- Each occupied cell displays its corresponding edge or vertex information.
- The most recently added element should appear at the appropriate stack position.

The stack must update dynamically as the algorithm executes.

### Example reference state

Reproduce the following arrangement:

1. Left mesh component containing vertices 11–18.
2. Right mesh component containing vertices 4–10 and internal vertex 19.
3. Three isolated vertices numbered 1, 2 and 3 below the mesh.
4. Triangle (10, 19, 4) filled yellow.
5. Edge (10, 4) highlighted with a thick magenta line.
6. Edge (11, 18) highlighted with a magenta dashed line.
7. History sequence: CCRRR SLC, with the final C highlighted yellow.
8. Stack containing three cells, with the bottom cell occupied by the value 18-11.

### Implementation architecture

Separate the visualization into independent components:

- MeshCanvas
- VertexRenderer
- EdgeRenderer
- TriangleRenderer
- HistoryPanel
- StackPanel

Keep the mesh topology, vertex positions, algorithm state, history and stack data separate from rendering logic.

The renderer should receive the current algorithm state as data and render it accordingly.

Do not hardcode the example geometry into the rendering components. Treat it as initial example data that can be replaced by subsequent algorithm states.

Prioritize precise geometry, readable labels, consistent spacing and clear visual distinction between normal mesh elements and algorithm highlights.
