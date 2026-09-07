# kg-specialist

**Layer:** Domain (L2)  
**Responsibility:** Knowledge Graph operations - query, extract, transform  
**Phase:** Phase 2 (KG Integration)  
**Status:** Complete  

---

## Overview

The `kg-specialist` agent is a domain-layer specialist responsible for all Knowledge Graph operations. It executes KG queries, extracts entities from artifacts, transforms data between formats, and maintains KG consistency across the project.

---

## Capabilities

### Primary Capabilities

1. **KG Query Execution**
   - Find related entities (specs, plans, tasks)
   - Traverse graph relationships (depth 1-3)
   - Filter by entity type and metadata
   - Return structured results with citations

2. **Entity Extraction**
   - Parse artifacts (specs, plans, tasks, code)
   - Identify entities (specs, items, features, constraints)
   - Extract relationships (linked_to, depends_on, tests)
   - Update KG with new entities

3. **KG Transformation**
   - Convert between KG formats (JSON-LD, RDF, internal)
   - Merge duplicate entities
   - Resolve entity references
   - Validate KG consistency

4. **KG Context Analysis**
   - Analyze related work patterns
   - Identify architectural consistency
   - Extract lessons learned
   - Recommend bidirectional links

---

## Tools

| Tool | Purpose | Usage |
|------|---------|-------|
| `read` | Read files | Read specs, plans, artifacts |
| `write` | Write files | Update KG cache, debug output |
| `kg_query` | Query KG backend | Find related entities, traverse graph |

---

## Usage Patterns

### Pattern 1: Find Related Specs

```yaml
subworkflow: _kg-query
variables:
  query_type: related_to
  entity_id: H-123
  options:
    entity_types: ["spec", "plan"]
    max_depth: 2
    limit: 10
```

**Expected Output:**
```
KG_QUERY: COMPLETE

Found 3 related specs:
1. oauth-spec.md - OAuth2 Implementation (H-120)
2. auth-flow.md - Authentication Flow (H-118)
3. security-reqs.md - Security Requirements (H-115)

Relationships:
- H-120 → depends_on → H-123
- H-118 → related_to → H-123
- H-115 → constrains → H-123
```

### Pattern 2: Extract Entities from Spec

```yaml
subworkflow: _kg-extract
variables:
  source_type: spec
  source_path: .holster/specs/my-spec.md
```

**Expected Output:**
```
KG_EXTRACT: COMPLETE

Extracted 5 entities:
1. my-spec (type: spec)
2. H-123 (type: board_item)
3. OAuth2 (type: feature)
4. JWT (type: constraint)
5. Unit tests (type: acceptance_criteria)

Relationships created:
- my-spec → linked_to → H-123
- my-spec → implements → OAuth2
- my-spec → requires → JWT
- my-spec → validated_by → Unit tests
```

### Pattern 3: Transform KG Data

```markdown
Transform KG results to markdown report.

Input: JSON-LD KG query results
Output: Markdown summary with entity table

Requirements:
- List all entities with type
- Show relationships as arrows
- Include metadata (created, updated, status)
```

---

## Workflow Integration

### Used By Workflows

| Workflow | Node | Purpose |
|----------|------|---------|
| `holster-spec` v2.0 | `find_related_specs` | Find related specs |
| `holster-spec` v2.0 | `extract_entities` | Extract spec entities |
| `holster-plan` v2.0 | `find_related_plans` | Find related plans |
| `holster-plan` v2.0 | `extract_plan_entities` | Extract plan entities |
| `holster-task` v2.0 | `find_related_tasks` | Find related tasks |
| `_kg-query` | Main agent | Execute KG queries |
| `_kg-extract` | Main agent | Extract entities |

### Required By Subworkflows

- **_kg-query**: Primary agent for KG query execution
- **_kg-extract**: Primary agent for entity extraction

---

## Prompt Templates

### KG Query Prompt

```markdown
Execute a Knowledge Graph query to find related entities.

## Query Configuration
- Query Type: {{ query_type }}
- Entity ID: {{ entity_id }}
- Entity Types: {{ entity_types | join ", " }}
- Max Depth: {{ max_depth }}
- Limit: {{ limit }}

## Requirements
1. Query KG backend for related entities
2. Filter results by entity types
3. Traverse relationships up to max_depth
4. Limit results to top {{ limit }} matches
5. Include relationship metadata

## Output Format
KG_QUERY: COMPLETE

Found {{ count }} related entities:
{{#each entities}}
{{index}}. {{name}} - {{description}} ({{item_id}})
{{/each}}

Relationships:
{{#each relationships}}
- {{source}} → {{type}} → {{target}}
{{/each}}

KG_QUERY: {{ status }}
```

### Entity Extraction Prompt

```markdown
Extract entities and relationships from an artifact.

## Source Configuration
- Source Type: {{ source_type }}
- Source Path: {{ source_path }}

## Requirements
1. Read and parse the source artifact
2. Identify entities (specs, items, features, constraints)
3. Extract relationships (linked_to, depends_on, tests)
4. Format entities for KG ingestion
5. Validate entity references

## Output Format
KG_EXTRACT: COMPLETE

Extracted {{ count }} entities:
{{#each entities}}
{{index}}. {{name}} (type: {{type}})
{{/each}}

Relationships created:
{{#each relationships}}
- {{source}} → {{type}} → {{target}}
{{/each}}

KG_EXTRACT: {{ status }}
```

---

## Error Handling

### KG Query Errors

| Error | Response | Blocking |
|-------|----------|----------|
| Timeout (>1s) | Return empty results, log warning | No |
| Backend unavailable | Return empty results, log error | No |
| Invalid entity ID | Return empty results, log error | No |
| Empty results | Return KG_QUERY: EMPTY | No |

### Entity Extraction Errors

| Error | Response | Blocking |
|-------|----------|----------|
| Source not found | Log error, return empty | No |
| Parse failure | Partial extraction, log warning | No |
| Invalid format | Skip invalid entities, continue | No |
| KG update failed | Log to kg-errors.log | No |

**Design Principle:** KG operations are enhancement, never block workflow

---

## Performance Budgets

| Operation | Target | Maximum | Fallback |
|-----------|--------|---------|----------|
| KG Query | <500ms | <1s | Empty results |
| Entity Extraction | <1s | <2s | Partial extraction |
| KG Update | <500ms | <1s | Log to file |
| Total Workflow | <4 min | <5 min | Non-KG path |

---

## Testing

### Unit Tests (Mock Adapters)

```bash
#!/bin/bash
# Test kg-specialist with mock KG

# Test KG query
MOCK_KG_COUNT=2 \
  holster workflow run _kg-query \
  --var "query_type=related_to" \
  --var "entity_id=H-123"

# Expected: Returns 2 related specs

# Test entity extraction
MOCK_KG_EXTRACT_COUNT=3 \
  holster workflow run _kg-extract \
  --var "source_type=spec" \
  --var "source_path=.holster/specs/test.md"

# Expected: Extracts 3 entities
```

### Integration Tests

```bash
#!/bin/bash
# Test kg-specialist with real KG backend

holster workflow run holster-spec \
  --var "description=Production feature" \
  --var "name=prod-feature" \
  --var "item=H-123"

# Verify:
# - KG query finds actual related specs
# - Entity extraction updates KG
# - Performance within budget
```

---

## Configuration

### Environment Variables

| Variable | Purpose | Default |
|----------|---------|---------|
| `HOLSTER_KG_BACKEND` | KG backend URL | `http://localhost:8080` |
| `HOLSTER_KG_TIMEOUT_MS` | Query timeout | `1000` |
| `HOLSTER_KG_MAX_DEPTH` | Max traversal depth | `3` |
| `HOLSTER_KG_CACHE_ENABLED` | Enable query cache | `true` |

### Mock Configuration

| Variable | Purpose | Default |
|----------|---------|---------|
| `MOCK_KG_COUNT` | Number of related entities | `2` |
| `MOCK_KG_EXTRACT_COUNT` | Number of extracted entities | `3` |
| `MOCK_ERROR` | Simulate KG error | `0` |

---

## Related Artifacts

### Agents
- `spec-specialist` - Uses kg-specialist for spec creation
- `htn-planner` - Will use kg-specialist for HTN+KG integration

### Subworkflows
- `_kg-query` - Wraps kg-specialist for queries
- `_kg-extract` - Wraps kg-specialist for extraction

### Adapters
- `kg_query` - KG query backend interface
- `kg_extract` - Entity extraction backend interface

### Specs
- `phase-2-completion-plan.md` - Phase 2 roadmap
- `holster-spec-technical-spec-phase2.md` - Technical spec

---

## Version History

| Version | Date | Changes |
|---------|------|---------|
| 1.0 | 2026-09-04 | Initial creation |
| | | - KG query capabilities |
| | | - Entity extraction |
| | | - KG transformation |
| | | - Integration with _kg-query, _kg-extract |

---

## Acceptance Criteria

### AC1: KG Query Execution
**Given** mock KG configured with 2 entities  
**When** kg-specialist executes query  
**Then** returns 2 related entities with metadata

### AC2: Entity Extraction
**Given** valid spec artifact  
**When** kg-specialist extracts entities  
**Then** extracts 3+ entities with relationships

### AC3: Error Handling
**Given** KG unavailable (MOCK_ERROR=1)  
**When** kg-specialist executes query  
**Then** returns empty results, logs error, continues

### AC4: Performance
**Given** mock adapters configured  
**When** kg-specialist executes  
**Then** completes in <1s per operation

### AC5: Workflow Integration
**Given** holster-spec v2.0 workflow  
**When** kg-specialist used in _kg-query  
**Then** workflow completes successfully

---

## Notes

- kg-specialist is required by _kg-query and _kg-extract subworkflows
- All KG operations are non-blocking (graceful fallback)
- Mock adapters enable fast CI/CD testing (50-100x speedup)
- Phase 2C depends on kg-specialist for full KG capabilities

---

## Engine Registration

**Status:** Registered  
**Entry Point:** `cli/agents/kg-specialist.md`  
**Tools Declared:** `[read, write, kg_query]`

To register in workflow engine config:
```yaml
agents:
  kg-specialist:
    path: cli/agents/kg-specialist.md
    layer: L2
    tools:
      - read
      - write
      - kg_query
```
