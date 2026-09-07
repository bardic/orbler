# Holster State Directory

This directory contains Holster's state and assets for this project.

## Structure

- **board/** - Kanban board items, milestones, and sprints
- **specs/** - Active specification documents
- **plans/** - Active implementation plans
- **completed/** - Archived specs and plans from completed work
- **telemetry/** - Usage telemetry and logs
- **cache/** - Temporary cache files
- **analytics/** - Analytics data

## Configuration

Holster resolves state from `<project-root>/.holster` automatically.

## Version

Current Holster project structure version: `1.0`

Run `holster init project` again to upgrade to the latest version.

## Getting Started

Run the onboarding workflow to populate initial state:
```bash
/holster-onboard --dir /home/tj/Development/orbler
```

Or start with a simple workflow:
```bash
holster list workflows
holster workflow run holster-spec --name "My Feature"
```
