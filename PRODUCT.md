# molis-drop

<!-- impeccable:product-schema 1 -->

## Platform

macOS 14 or later. The menu bar opens a resizable workbench built with SwiftUI and AppKit. A separate, self-contained HTML prototype documents the approved interaction.

## Users

People who work across documents, screenshots, web pages and snippets. A first visit needs only a Mac and the included sample. Users can configure their own model through Molis Prologue, or choose Codex, Claude Code or Gemini CLI.

## Product purpose

Drop in a file, review a working copy, choose an action, and take the result away as a new file. A question can stay in a conversation or become a result. Users can compare outputs with the source used for the task and reuse them as independent inputs.

## Interaction principles

1. Preserve originals. Adding or previewing content never sends it to a model.
2. Offer a local first success. Extract text from a sample PDF, then compare, copy or export it.
3. Show the file, target, permissions, image scope and possible costs before execution. Make it easy to return to the source without losing an option.
4. Keep attachments and completed conversation history distinct. If an answer cannot be saved, retry the local write independently.
5. Make selection, hiding and deletion unambiguous. Each destructive operation names what will be lost.
6. Follow the Molis Work palette and visual hierarchy. Keep the drop mark, six-way file wheel and native macOS controls.

## Accessibility and verification

Use keyboard-reachable controls, readable contrast, system text and visible focus. Verify English and Chinese at regular and minimum window sizes, in dark and light appearance. Respect Reduce Motion. See [the approved experience](specs/molis-drop/spec.md), [design tokens](DESIGN.md) and [model boundaries](specs/prologue-byok/spec.md).
