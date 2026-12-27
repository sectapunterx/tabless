# Desktop interaction audit · 0.13.9

The starting inventory covered the 196 top-level QML files in 0.13.8.
The counts below refer to source declarations. A shared component can appear
many times in a running window. This is a source review and automated regression
plan, not a claim that every OS and account combination was exercised by hand.

## What changed

| Area | Behavior to preserve or verify | Regression suites |
| --- | --- | --- |
| Screen editor | Click beside Widgets, Screen or Sidebar. The popup closes and the draft stays. A second press on the trigger toggles the popup. Keep the menu inside the overlay and flip above the button when space allows. | WorkspaceStudio, DialogOutsideClick |
| Widget catalog | Start in search. Down enters the results. Arrows move through the grid, scrolling the focused card into view. The grid occupies one Tab stop. Enter adds the focused result. Esc leaves the editor open. | WorkspaceStudio, KeyboardReach |
| Long screens | Scroll to a low widget, switch screens, then return. Remember the offset per profile and screen for this session. Keep drag and resize handles in control of the pointer during editing. | WorkspaceStudio |
| Layout changes | Offer Save, Discard or Keep editing on cancel or quit. Esc cancels this prompt. A tray hide keeps the live draft. Explicit tray quit and update installation pass through the layout and task guards. | WorkspaceStudio, TaskEditor |
| Task and note attachments | Right-click a chip or press Shift+F10 / Menu. Open, reveal in the file manager, copy name or stored path, or detach where allowed. A script still requires confirmation. Undo can restore a detached file. | Attachments, ImageViewer |
| Markdown and file views | Reveal the file from a stored link, picture or preview. Use Find in a text or log preview, then Esc to return to the text. A second Esc closes the viewer. Only local store IDs are resolved. | Attachments, ImageViewer, NotesView |
| Notes, Docs, task descriptions, calendar and capture | Up and Down at the first and last visual rows reach the text boundary. Shift extends selection. Wrapped rows, composition, suggestions, reminder times and modified arrows retain their own navigation. | MdBlockEditing, NotesView, Attachments, SelfReminder |
| Forms, search, settings, imports and utilities | Use the shared text menu with platform shortcut labels, read-only handling and protected password fields. Keep content selectable while labels and buttons remain controls. | AuditMenus, SettingsView, KeyboardCursor |
| Commands, lists and task actions | Confirm explicit copy operations. Suppress key repeat on shared activations and quick submission. Guard the Docs commit against duplicate calls. | AuditTasks, KeyboardReach, TaskEditor |
| Shared controls | Mouse or touch hides keyboard rings. Keyboard navigation restores them. Menus allow a window margin. Batch selection pickers dismiss outside. | ScaleLayout, AuditMenus, DialogOutsideClick |

## Scope and exceptions

- The inventory found 45 single-line fields and 12 visible multiline fields without an attached menu. The remaining bare multiline control is the hidden source buffer in MdBlockEditor. The visible editor has its own menu.
- Shared behavior reaches 332 ClickArea declarations plus the controls using FocusRing. The existing OS key mapping, editable text selection, window geometry, sidebar width and note column preferences remain in place.
- Pickers and menus can dismiss freely. A dialog holding a draft must settle it first. Autocomplete and transient hover cards have their own focus and dismissal logic. Forcing a single close policy on every popup would lose input.
- Scroll offsets are transient. Wheel and scrollbar activity must not serialize a workspace or change its dirty flag. A copied path points at the managed copy, whose filename may be a hash.
- For native acceptance, reveal a stored log in Explorer, Finder and a Linux file manager, check the selected item or folder, exercise the tray with an unsaved draft, and move a narrow window between displays with different scaling. Automated tests avoid opening external applications or quitting the host.
