---
name: hermes-official-skill-library
description: Load and use Hermes official optional skills inside the Hermes runtime app only.
category: hermes
version: 20260617.1
metadata:
  hermes:
    source: official
    sourceType: 1
    trustLevel: 1
    loadMode: 1
    catalogUrl: https://hermes-agent.nousresearch.com/docs/reference/skills-catalog
    tags:
      - hermes
      - official
      - skills
---

# Hermes Official Skill Library

This skill belongs to the standalone Hermes marketplace app. It must not be
registered as a NexusGen system skill and must not be injected into the base
NexusGen skill list.

## Scope

Use Hermes official optional skills only inside the Hermes runtime app. The
official source is `official`, which Hermes treats as built-in trusted optional
skills maintained with the Hermes Agent project.

## Loading Contract

- Browse official skills with `hermes skills browse --source official`.
- Install a reviewed official skill with `hermes skills install official/<category>/<skill>`.
- Reset a modified bundled skill with `hermes skills reset <name>`.
- Restore a bundled skill with `hermes skills reset <name> --restore --yes`.

## Safety Boundary

Installing or enabling official Hermes skills does not grant host access by
itself. File reads, file writes, image generation, shell execution, and external
network operations remain constrained by the Hermes app runtime policy and by
NexusGen-mediated tool access.

## App Integration

The application manifest declares this skill library under both `skills` and
`component.skills`. Marketplace clients should display it as an app-scoped skill
library, not as a global NexusGen system skill.
