---
name: Agent Awake
description: A dark room with one light source, the amber line leaking from a closed MacBook lid.
colors:
  graphite: "#0b0b0d"
  graphite-raised: "#111114"
  graphite-sunk: "#08080a"
  hairline: "rgb(255 255 255 / 0.08)"
  hairline-strong: "rgb(255 255 255 / 0.14)"
  text: "#ececef"
  muted: "#a3a3ad"
  faint: "#81818b"
  silver-hi: "#e6e7ea"
  silver: "#b9bbc2"
  silver-lo: "#7d8088"
  amber: "#ffb547"
  amber-hot: "#ff9d2e"
  amber-ink: "#2a1600"
  gap-light: "#ffd391"
typography:
  display:
    fontFamily: "Onest, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(38px, 4.1vw, 62px)"
    fontWeight: 600
    lineHeight: 0.98
    letterSpacing: "-0.035em"
  headline:
    fontFamily: "Onest, ui-sans-serif, system-ui, sans-serif"
    fontSize: "clamp(32px, 3.6vw, 52px)"
    fontWeight: 600
    lineHeight: 1.04
    letterSpacing: "-0.03em"
  title:
    fontFamily: "Onest, ui-sans-serif, system-ui, sans-serif"
    fontSize: "21px"
    fontWeight: 600
    letterSpacing: "-0.015em"
  body:
    fontFamily: "Onest, ui-sans-serif, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: 1.55
  label:
    fontFamily: "Onest, ui-sans-serif, system-ui, sans-serif"
    fontSize: "14px"
    fontWeight: 400
  mono:
    fontFamily: "JetBrains Mono, ui-monospace, SF Mono, Menlo, monospace"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: 1
rounded:
  pill: "999px"
  surface: "14px"
  inset: "12px"
  control: "8px"
spacing:
  gutter: "clamp(20px, 5vw, 64px)"
  max: "1200px"
  column-gap: "56px"
  panel-pad: "32px"
  section: "clamp(110px, 16vh, 180px)"
components:
  button-primary:
    backgroundColor: "{colors.silver-hi}"
    textColor: "#111111"
    typography: "{typography.label}"
    rounded: "{rounded.pill}"
    padding: "0 20px"
    height: "44px"
  button-primary-hover:
    backgroundColor: "#ffffff"
  button-secondary:
    backgroundColor: "{colors.graphite-raised}"
    textColor: "{colors.text}"
    rounded: "{rounded.pill}"
    padding: "0 20px"
    height: "44px"
  button-quiet:
    backgroundColor: "{colors.graphite-raised}"
    textColor: "{colors.text}"
    rounded: "{rounded.pill}"
    padding: "0 16px"
    height: "38px"
  command-block:
    backgroundColor: "{colors.graphite-sunk}"
    textColor: "{colors.silver-hi}"
    typography: "{typography.mono}"
    rounded: "{rounded.inset}"
    padding: "6px 6px 6px 16px"
  panel:
    backgroundColor: "{colors.graphite-raised}"
    textColor: "{colors.text}"
    rounded: "{rounded.surface}"
    padding: "{spacing.panel-pad}"
  status-pill:
    backgroundColor: "rgb(11 11 13 / 0.7)"
    textColor: "{colors.muted}"
    typography: "{typography.mono}"
    rounded: "{rounded.pill}"
    padding: "9px 14px"
  agent-chip:
    backgroundColor: "transparent"
    textColor: "{colors.text}"
    rounded: "{rounded.pill}"
    padding: "0 16px"
    height: "44px"
---

# Design System: Agent Awake

## Overview

**Creative North Star: "The Lid-Gap Light"**

The page is a dark graphite room lit by one source: the warm line that leaks from the gap of a closed MacBook lid. That light is the product, so it appears only where something is awake. Everything else is aluminium and hairline: silver neutrals, 1px borders at 8 to 14 percent white, flat surfaces, Onest set tight and plain. The site shows the mechanism instead of claiming it: a hero scene that plays "without Agent Awake" (lid closes, task breaks) against "with Agent Awake" (amber seam, sparks, task result, sleep), three crossed-out hacks, a comparison by category, and a menu bar replica.

Light leaves the lid seam as small sparks inside the hero stage. They gather and loosely orbit near the pointer or touch. A soft silver reflection follows the pointer across the hero over the neutral graphite gradient. The seam light fades at its ends. The hero loop and particles pause offscreen and are static under reduced motion.

**Key Characteristics:**
- Near-black graphite ground (#0b0b0d), never pure black.
- One amber light family, reserved for awake states.
- Hairline borders and tonal steps instead of shadows.
- Onest for every voice line; JetBrains Mono only for terminal, status and time data.
- One canvas of small sparks in the hero stage. Pointer or touch moves nearby sparks; reduced motion removes them.

## Colors

A graphite-and-aluminium neutral set with a single warm light.

### Primary
- **Lid Amber** (#ffb547): the awake signal. Live status dots, the working segment of the night timeline, the terminal cursor and agent name, the battery floor marker, the "done" pin, the active step, focus rings and selection.
- **Hot Amber** (#ff9d2e): the brighter end of the same light, for the cursor-hot state of the gap.
- **Gap Light** (#ffd391): the physical lit line itself (laptop gap, desk and battery lids), always with a two-layer warm bloom.
- **Amber Ink** (#2a1600): text set on solid amber.

### Neutral
- **Graphite** (#0b0b0d): page ground. **Raised** (#111114): panels and buttons. **Sunk** (#08080a): command wells.
- **Hairline** (8% white) and **Hairline Strong** (14% white): every border and divider.
- **Text** (#ececef), **Muted** (#a3a3ad) for supporting copy, **Faint** (#81818b) for meta, axes and footnotes.
- **Silver Hi / Silver / Silver Lo** (#e6e7ea, #b9bbc2, #7d8088): aluminium. The primary button face, the brand mark, the battery fill, inactive step dots.

- **Fail Red** (#ff6b5e): only for the broken task in the "without" scene (switch thumb, status dot, work window error line).
- **Screen wallpaper**: the laptop screen shows a warm amber-to-violet wallpaper behind the agent window. It is screen content, the only place a second hue appears.

### Named Rules
**The Awake-Only Rule.** Amber means something is awake right now, or the user is about to act (focus ring, cursor glow). It never decorates a heading, a card or a background wash that is not lit by the lid.

**The One Source Rule.** Every warm glow on the page is traceable to a lid gap or to the cursor. Neutral graphite gradients are allowed beyond the two scene lights.

## Typography

**Display / Body Font:** Onest (fallback ui-sans-serif, system-ui), self-hosted, variable 300 to 800, Cyrillic and Latin subsets.
**Mono Font:** JetBrains Mono (fallback ui-monospace, SF Mono, Menlo), 400 to 700.

**Character:** Onest speaks in short plain statements that end with a period; JetBrains Mono is what the machine says.

### Hierarchy
- **Display** (600, clamp(38px, 4.1vw, 62px), 0.98, -0.035em): the hero headline only, one line per span.
- **Headline** (600, clamp(32px, 3.6vw, 52px), 1.04, -0.03em): section heads. Panel heads step down to clamp(22px, 2vw, 28px).
- **Title** (600, 21px, -0.015em): step, spec and legal subheads. Weight 500 for list items (hacks, FAQ, agents title).
- **Body** (400, 17px/1.55; 16px under 640px): muted copy capped at 34 to 66ch.
- **Label** (400 to 500, 12.5 to 15px): nav, buttons, notes. Never uppercase, never tracked out.
- **Mono** (400, 12 to 13px): terminal, status pill, timeline axis, timestamps, install command, log text.

### Named Rules
**The Machine Voice Rule.** JetBrains Mono appears only for terminal output, live status, time and measured data. Headings and prose stay in Onest.

## Layout

Content sits in a 1200px column with a fluid gutter of clamp(20px, 5vw, 64px). Sections use asymmetric two-column grids (6/7, 5/7, 7/5, 4/8) with a 56px column gap, separated by large vertical air (clamp(110px, 16vh, 180px)) rather than rules or bands. The hero fills the first viewport: copy left, the larger laptop scene right. Demo panels share a 12-column grid at a 16px gap, sized 7+5 then 12. At 960px every grid collapses to one column and the nav links hide; at 640px panel padding drops to 24px, the step line turns vertical and the timeline labels hide except the working segment.

## Elevation & Depth

Flat by default. Depth comes from three graphite tones (sunk, ground, raised) and hairline borders, plus real light: the lid gap's warm bloom and the scene glow. Shadows exist only on things that float over the page.

### Shadow Vocabulary
- **Popover** (`box-shadow: 0 18px 40px -12px rgb(0 0 0 / 0.7)`): agent hover cards.
- **Menu** (`box-shadow: 0 24px 48px -16px rgb(0 0 0 / 0.75), 0 2px 6px rgb(0 0 0 / 0.4)`): the menu bar dropdown replica.
- **Gap bloom** (`box-shadow: 0 0 10px 2px rgb(255 170 60 / 0.9), 0 8px 40px 10px rgb(255 150 40 / 0.35)`): every lit lid line.

### Named Rules
**The Real Light Rule.** A glow is a light source, not elevation. No glass, no blur panels, no gradients on text.

## Shapes

Surfaces (panels, timeline, desk) use a 14px radius; inset wells and floating cards 12px; small controls 8px; buttons, chips, tabs and the status pill are full pills (999px). Borders are always 1px hairlines; dashed hairlines mark "later" agents and the timeline axis. The laptop is drawn in CSS 3D with container-relative units, its aluminium built from linear gradients.

## Components

### Buttons
- **Shape:** pill (999px), 44px tall, 38px quiet.
- **Primary:** Silver Hi face, near-black text, weight 600, no border. Hover goes to white.
- **Secondary:** Raised graphite, Hairline Strong border, Text color, weight 500.
- **Hover / Focus:** a cursor-following amber radial (28% secondary, 55% primary) fades in under the label; border brightens to 24% white; press moves 1px down. Focus is a 2px amber outline at 3px offset.

### Command Block
Sunk graphite well, Hairline Strong border, 12px radius. Amber `$` prompt, mono command in Silver Hi, scrolling horizontally. Copy button is an 8px-radius 7% white chip that turns amber on success; under 640px it shrinks to an icon.

### Panels
Raised graphite, 14px radius, hairline border, 32px padding. On fine pointers a 260px amber radial lights only the 1px border near the cursor (masked to the edge, never the fill).

### Status Pill and Agent Chips
Status pill: mono 13px, Muted, graphite at 70% over the scene, hairline border, with a 7px amber dot that goes grey when the Mac sleeps. Agent chips: pill outline, a dot that is amber only while that agent runs in the scene; hover tints border and fill amber at 50% and 5%; unsupported agents are dashed and Faint.

### Navigation
Sticky full-width graphite background, with a short fade below the nav row. Brand mark in Silver Hi, links Muted to Text on hover, one quiet button on the right. Links hide under 960px.

### The Lid Scene (signature)
A CSS 3D silver MacBook with a rounded casing, dark keyboard, camera notch and a hinged screen. The screen shows original CLI illustrations that switch between Codex, Claude Code and OpenCode. The hero explicitly names support for the desktop apps. With Agent Awake, the seam lights while the lid is closed and the workspace shows the completed task when the lid opens again. Without it, the Mac sleeps after the lid closes and the task is interrupted. The mode and agent controls pin their selection. The lid and pause controls work by pointer, touch and keyboard. The chassis and lid each use extruded rounded profiles with a thin bright seam between them in awake states.

The scene is the main animation. On scroll, headings, copy, comparison, photos, setup instructions, menu demo and FAQs enter once as they reach the viewport. Content is visible without scripting, and all states are usable with reduced motion.

The holder photo (site/assets/hack-clamp.webp) was generated with built-in ImageGen from the user-provided clip reference. Prompt: a single three-pronged brushed-metal lid holder seen from front left, a silver laptop on a warm walnut desk, with a gray plaster background.

## Do's and Don'ts

### Do:
- **Do** keep the ground at Graphite #0b0b0d and lift with #111114 and #08080a, not with shadows.
- **Do** use amber #ffb547 only for awake state, live data and focus; every warm glow traces to a lid gap or the cursor.
- **Do** set terminal, status, time and measured values in JetBrains Mono, and everything else in Onest.
- **Do** drive every cursor light from the one pointer listener, and only for `(hover: hover) and (pointer: fine)` without reduced motion.
- **Do** give reduced motion a complete still state: the lid closed and lit, final values shown, transitions at 0.01ms.
- **Do** use 1px hairlines at 8% or 14% white and the 14px / 12px / 8px / pill radius set.

### Don't:
- **Don't** use pure #000, glass, backdrop blur or gradients on text.
- **Don't** add a second accent hue or decorative amber washes.
- **Don't** build a grid of identical feature cards. The hero carries exactly three perk pills (no timers, only while the agent works, saves battery); no other badge rows.
- **Don't** use mono for headings or prose, or set labels in tracked uppercase.
- **Don't** show agent logos or mascots; agent names are text with a status dot. The terminal scenes show original example tasks for each agent.
- **Don't** animate under reduced motion: no sparks, no scene loop (a still closed, lit state).
