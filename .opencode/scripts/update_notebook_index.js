#!/usr/bin/env node
/**
 * Automated Notebook Index Update Script
 * 
 * Usage: node update_notebook_index.js <notebook_id> <index_note_id>
 * 
 * This script regenerates the index note for a given notebook.
 * It should be called after creating/updating notes or during session closure.
 */

const NOTEBOOK_ID = process.argv[2];
const INDEX_NOTE_ID = process.argv[3];

if (!NOTEBOOK_ID || !INDEX_NOTE_ID) {
  console.error('Usage: node update_notebook_index.js <notebook_id> <index_note_id>');
  process.exit(1);
}

// This would be called from within OpenCode's execute tool
// Example usage in OpenCode:
/*
const result = await tools["open-notebook"]["list_notes"]({
  notebook_id: "notebook:cbtnil1cc1f5s8igcd7t",
  limit: 100
});

const notes = result.notes;

// Generate index content
const indexContent = generateIndex(notes, "langserv");

// Update the index note
await tools["open-notebook"]["update_note"]({
  note_id: "note:pxvax01expx2cvoe0kmy",
  content: indexContent
});
*/

function generateIndex(notes, repoName) {
  const today = new Date().toISOString().split('T')[0];
  
  // Categorize notes by type
  const sessions = notes.filter(n => n.title.startsWith("Session"));
  const decisions = notes.filter(n => n.title.startsWith("Decision"));
  const codeMaps = notes.filter(n => n.title.startsWith("Code Map"));
  const refs = notes.filter(n => n.title.startsWith("Ref"));
  const gotchas = notes.filter(n => n.title.startsWith("Gotcha"));
  const runbooks = notes.filter(n => n.title.startsWith("Runbook"));
  const checkpoints = notes.filter(n => n.title.startsWith("Checkpoint"));
  
  // Find most recent session
  const recentSession = sessions
    .sort((a, b) => new Date(b.updated) - new Date(a.updated))[0];
  
  // Format note list
  const formatNotes = (notes) => 
    notes.map(n => 
      `- **${n.title}**\n  ID: \`${n.id}\`\n  Updated: ${n.updated.split('T')[0]}`
    ).join('\n');
  
  return `Date: ${today}
Repo: ${repoName}     Branch: main     Commit: (current)
Components: notebook-index
Symbols: (index note)
Keywords: index, notebook, quick-reference, navigation
Tags: #index #notebook #reference
Status: active
Related: All ${repoName} notes

## Purpose
Centralized index of all notes in the ${repoName} notebook. Use this for quick navigation without searching.

## Note Index by Type

### Session Notes
${formatNotes(sessions) || 'None'}

### Decision Notes
${formatNotes(decisions) || 'None'}

### Code Map Notes
${formatNotes(codeMaps) || 'None'}

### Ref Notes
${formatNotes(refs) || 'None'}

### Gotcha Notes
${formatNotes(gotchas) || 'None'}

### Runbook Notes
${formatNotes(runbooks) || 'None'}

### Checkpoint Notes
${formatNotes(checkpoints) || 'None'}

## Quick Access

### Most Recent Session
${recentSession?.title || 'None'}

### Active Code Maps
${codeMaps.filter(n => !n.title.includes("superseded")).map(n => n.title).join('\n') || 'None'}

### Critical Gotchas
${gotchas.map(n => n.title).join('\n') || 'None'}

## Usage

### To Read a Note
\`\`\`javascript
const note = await tools["open-notebook"]["get_note"]({
  note_id: "note:xxxxx"  // Copy ID from above
});
\`\`\`

### To Update a Note
\`\`\`javascript
await tools["open-notebook"]["update_note"]({
  note_id: "note:xxxxx",
  content: "updated content"
});
\`\`\`

### To Search Within Notebook
\`\`\`javascript
await tools["open-notebook"]["search"]({
  notebook_id: "${NOTEBOOK_ID}",
  query: "search terms",
  search_notes: true,
  search_sources: false
});
\`\`\`

## Maintenance

**This index should be updated when:**
1. New notes are created
2. Notes are superseded or archived
3. Major decisions are made

**Last Updated:** ${today}
**Total Notes:** ${notes.length}
`;
}

console.log('Index generation script ready.');
console.log('Use within OpenCode execute tool to update notebook indexes.');