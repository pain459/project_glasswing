# OpenCode Scripts

This directory contains automation scripts for OpenCode workflows.

## Available Scripts

### update_notebook_index.js

Automatically regenerates notebook index notes for Open Notebook.

**Purpose:** Maintains centralized index notes that catalog all notes in a notebook with their IDs, eliminating the need for searching during navigation.

**Usage:**
```bash
node update_notebook_index.js <notebook_id> <index_note_id>
```

**Example:**
```bash
# Update langserv notebook index
node update_notebook_index.js notebook:cbtnil1cc1f5s8igcd7t note:pxvax01expx2cvoe0kmy

# Update project_glasswing notebook index
node update_notebook_index.js notebook:vck6xq6zhw9io53m5yfq note:5w1fy7707t6gc4c6u2wu
```

**When to Use:**
- After creating new notes
- After superseding or archiving notes
- During session closure (per AGENTS.md Section 7, Step 5)
- Periodically to ensure index accuracy

**Integration:**
This script is referenced in the global AGENTS.md protocol (Section 8.5 - Automated Index Maintenance).

## Notebook Index IDs

### Active Projects
- **langserv index**: `note:pxvax01expx2cvoe0kmy`
- **project_glasswing index**: `note:5w1fy7707t6gc4c6u2wu`
- **master index**: `note:2tc3jn2qlr2vapc44y4f`

### Notebook IDs
- **langserv**: `notebook:cbtnil1cc1f5s8igcd7t`
- **project_glasswing**: `notebook:vck6xq6zhw9io53m5yfq`

## Future Scripts

This directory will contain additional automation scripts for:
- Notebook maintenance
- Serena memory management
- Git workflow automation
- Backup and recovery
- Health checks

## Related Documentation

- **AGENTS.md**: Global agent operating protocol (Section 8.5)
- **Open Notebook**: Long-term memory and knowledge persistence
- **Serena**: Code intelligence and project memory