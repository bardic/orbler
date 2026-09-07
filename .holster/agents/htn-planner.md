# htn-planner

**Layer:** Domain (L2)  
**Responsibility:** HTN (Hierarchical Task Network) planning - decompose, score, replan  
**Phase:** Phase 2 (HTN Integration)  
**Status:** Complete  

---

## Overview

The `htn-planner` agent is a domain-layer specialist responsible for HTN (Hierarchical Task Network) planning operations. It decomposes high-level goals into actionable tasks, scores plan quality, and replans when execution fails or requirements change.

---

## Capabilities

### Primary Capabilities

1. **HTN Decomposition**
   - Break down high-level goals into primitive tasks
   - Generate hierarchical task trees
   - Identify dependencies and ordering constraints
   - Estimate task complexity and effort

2. **Plan Scoring**
   - Evaluate plan quality against multiple criteria
   - Score based on completeness, feasibility, efficiency
   - Compare alternative decompositions
   - Recommend optimal plan variants

3. **HTN Replanning**
   - Detect plan execution failures
   - Identify failed tasks and cascading impacts
   - Generate alternative paths to goals
   - Minimize disruption to existing work

4. **Plan Analysis**
   - Identify critical path tasks
   - Detect resource conflicts
   - Analyze task dependencies
   - Estimate completion timelines

---

## Tools

| Tool | Purpose | Usage |
|------|---------|-------|
| `read` | Read artifacts | Read specs, plans, tasks, code |
| `write` | Write plans | Save HTN plans, debug output |
| `htn_decompose` | Decompose goals | Break down high-level goals |
| `htn_score` | Score plans | Evaluate plan quality |

---

## Usage Patterns

### Pattern 1: Decompose High-Level Goal

```yaml
subworkflow: _htn-decompose
variables:
  goal: "Implement OAuth2 authentication"
  spec_path: .holster/specs/oauth-spec.md
  max_depth: 3
```

**Expected Output:**
```
HTN_DECOMPOSE: COMPLETE

Goal: Implement OAuth2 authentication

Task Hierarchy:
L1: Implement OAuth2 authentication
├─ L2: Add OAuth2 dependencies
│  ├─ L3: Add oauth2 package to go.mod
│  ├─ L3: Add JWT library dependency
│  └─ L3: Update vendor modules
├─ L2: Create OAuth2 handlers
│  ├─ L3: Create /auth/login handler
│  ├─ L3: Create /auth/callback handler
│  └─ L3: Create /auth/logout handler
├─ L2: Implement token management
│  ├─ L3: Create token store interface
│  ├─ L3: Implement Redis token store
│  └─ L3: Add token refresh logic
└─ L2: Add tests
   ├─ L3: Write unit tests for handlers
   └─ L3: Write integration tests for flow

Total tasks: 12
Estimated effort: 5 days
Critical path: 3 days
```

### Pattern 2: Score Plan Quality

```yaml
subworkflow: _htn-score
variables:
  plan_path: .holster/plans/oauth-plan.md
  criteria:
    - completeness
    - feasibility
    - efficiency
    - testability
```

**Expected Output:**
```
HTN_SCORE: COMPLETE

Plan: oauth-plan.md

Scoring Results:
┌─────────────┬───────┬──────────┐
│ Criteria    │ Score │ Weight   │
├─────────────┼───────┼──────────┤
│ Completeness│ 85%   │ 30%      │
│ Feasibility │ 90%   │ 25%      │
│ Efficiency  │ 75%   │ 20%      │
│ Testability │ 80%   │ 25%      │
├─────────────┼───────┼──────────┤
│ TOTAL       │ 83%   │ 100%     │
└─────────────┴───────┴──────────┘

Recommendations:
- Add error handling tasks (completeness)
- Consider parallel execution (efficiency)
- Add more integration tests (testability)

Plan Quality: GOOD (83%)
```

### Pattern 3: Replan on Failure

```yaml
subworkflow: _htn-replan
variables:
  original_plan: .holster/plans/oauth-plan.md
  failed_tasks:
    - "Add oauth2 package to go.mod"
  failure_reason: "Company proxy blocks external packages"
  constraints:
    - "Must use approved vendor packages only"
```

**Expected Output:**
```
HTN_REPLAN: COMPLETE

Original Plan: oauth-plan.md
Failed Tasks: 1

Replan Strategy: Vendor-package substitution

Updated Task Hierarchy:
L1: Implement OAuth2 authentication
├─ L2: Add OAuth2 dependencies [MODIFIED]
│  ├─ L3: Copy oauth2 to vendor/ (manual)
│  ├─ L3: Add JWT library dependency
│  └─ L3: Update vendor modules
├─ L2: Create OAuth2 handlers [UNCHANGED]
├─ L2: Implement token management [UNCHANGED]
└─ L2: Add tests [UNCHANGED]

Impact Analysis:
- Tasks affected: 1 of 12 (8%)
- Effort change: +0.5 days
- Timeline impact: +1 day
- Dependencies: None broken

Replan Quality: HIGH (minimal disruption)
```

---

## Workflow Integration

### Used By Workflows

| Workflow | Node | Purpose |
|----------|------|---------|
| `holster-plan` v2.0 | `decompose_plan` | Break down plans into tasks |
| `holster-plan` v2.0 | `score_plan` | Evaluate plan quality |
| `holster-task` v2.0 | `replan_on_failure` | Replan when tasks fail |
| `_htn-decompose` | Main agent | HTN decomposition |
| `_htn-score` | Main agent | Plan scoring |
| `_htn-replan` | Main agent | Replanning |

### Required By Subworkflows

- **_htn-decompose**: Primary agent for HTN decomposition
- **_htn-score**: Primary agent for plan scoring
- **_htn-replan**: Primary agent for replanning

---

## Prompt Templates

### HTN Decomposition Prompt

```markdown
Decompose a high-level goal into actionable tasks using HTN planning.

## Goal Configuration
- Goal: {{ goal }}
- Spec Path: {{ spec_path }}
- Max Depth: {{ max_depth }}

## Requirements
1. Parse the spec to understand requirements
2. Identify high-level methods (L1 tasks)
3. Decompose into subtasks (L2, L3)
4. Identify dependencies and ordering
5. Estimate effort for each task
6. Identify critical path

## Output Format
HTN_DECOMPOSE: COMPLETE

Goal: {{ goal }}

Task Hierarchy:
{{ task_tree }}

Total tasks: {{ count }}
Estimated effort: {{ effort }}
Critical path: {{ critical_path }}

HTN_DECOMPOSE: {{ status }}
```

### Plan Scoring Prompt

```markdown
Score a plan's quality against multiple criteria.

## Plan Configuration
- Plan Path: {{ plan_path }}
- Criteria: {{ criteria | join ", " }}

## Scoring Criteria
1. **Completeness**: All requirements covered?
2. **Feasibility**: Tasks achievable with resources?
3. **Efficiency**: Optimal task ordering?
4. **Testability**: Tasks verifiable?

## Output Format
HTN_SCORE: COMPLETE

Plan: {{ plan_name }}

Scoring Results:
{{ score_table }}

TOTAL: {{ total_score }}%

Recommendations:
{{ recommendations }}

Plan Quality: {{ rating }} ({{ score }}%)
```

### HTN Replanning Prompt

```markdown
Replan when tasks fail or requirements change.

## Replan Configuration
- Original Plan: {{ original_plan }}
- Failed Tasks: {{ failed_tasks | join ", " }}
- Failure Reason: {{ failure_reason }}
- Constraints: {{ constraints | join ", " }}

## Requirements
1. Analyze failure impact on plan
2. Identify alternative methods
3. Generate new task decomposition
4. Minimize disruption to existing work
5. Update effort and timeline estimates

## Output Format
HTN_REPLAN: COMPLETE

Original Plan: {{ plan_name }}
Failed Tasks: {{ failed_count }}

Replan Strategy: {{ strategy }}

Updated Task Hierarchy:
{{ updated_tree }}

Impact Analysis:
- Tasks affected: {{ affected }} of {{ total }}
- Effort change: {{ effort_delta }}
- Timeline impact: {{ timeline_delta }}
- Dependencies: {{ dependency_status }}

Replan Quality: {{ rating }}
```

---

## Error Handling

### HTN Decomposition Errors

| Error | Response | Blocking |
|-------|----------|----------|
| Spec not found | Use goal description only | No |
| Goal too vague | Request clarification, use best guess | No |
| Decomposition fails | Return single-task plan | No |
| Timeout (>2s) | Return partial decomposition | No |

### Plan Scoring Errors

| Error | Response | Blocking |
|-------|----------|----------|
| Plan not found | Score based on goal only | No |
| Invalid criteria | Use default criteria | No |
| Parse failure | Score what's parseable | No |

### Replanning Errors

| Error | Response | Blocking |
|-------|----------|----------|
| Original plan missing | Create new plan from scratch | No |
| No alternatives found | Escalate with debug info | Yes |
| Constraints unsatisfiable | Log error, return best effort | No |

**Design Principle:** HTN planning enhances workflow, degrades gracefully

---

## Performance Budgets

| Operation | Target | Maximum | Fallback |
|-----------|--------|---------|----------|
| HTN Decompose | <2s | <3s | Single-task plan |
| Plan Score | <1s | <2s | Default scores |
| HTN Replan | <3s | <5s | Best-effort replan |
| Total Workflow | <5 min | <6 min | Non-HTN path |

---

## Testing

### Unit Tests (Mock Adapters)

```bash
#!/bin/bash
# Test htn-planner with mock adapters

# Test HTN decomposition
MOCK_HTN_DECOMPOSE_TASKS=5 \
  holster workflow run _htn-decompose \
  --var "goal=Test feature" \
  --var "spec_path=.holster/specs/test.md"

# Expected: Returns 5-task hierarchy

# Test plan scoring
MOCK_HTN_SCORE=85 \
  holster workflow run _htn-score \
  --var "plan_path=.holster/plans/test-plan.md"

# Expected: Returns 85% score

# Test replanning
MOCK_HTN_REPLAN_SUCCESS=1 \
  holster workflow run _htn-replan \
  --var "original_plan=.holster/plans/test.md" \
  --var "failed_tasks=task1"

# Expected: Returns replanned hierarchy
```

### Integration Tests

```bash
#!/bin/bash
# Test htn-planner with real workflows

holster workflow run holster-plan \
  --var "description=Implement OAuth2" \
  --var "name=oauth-plan" \
  --var "item=H-123"

# Verify:
# - HTN decomposition creates task hierarchy
# - Plan scoring evaluates quality
# - Replanning handles failures
# - Performance within budget
```

---

## Configuration

### Environment Variables

| Variable | Purpose | Default |
|----------|---------|---------|
| `HOLSTER_HTN_MAX_DEPTH` | Max task depth | `3` |
| `HOLSTER_HTN_TIMEOUT_MS` | Operation timeout | `3000` |
| `HOLSTER_HTN_SCORING_ENABLED` | Enable scoring | `true` |
| `HOLSTER_HTN_CACHE_ENABLED` | Enable plan cache | `true` |

### Mock Configuration

| Variable | Purpose | Default |
|----------|---------|---------|
| `MOCK_HTN_DECOMPOSE_TASKS` | Task count | `5` |
| `MOCK_HTN_SCORE` | Score percentage | `85` |
| `MOCK_HTN_REPLAN_SUCCESS` | Replan success | `1` |
| `MOCK_ERROR` | Simulate error | `0` |

---

## Related Artifacts

### Agents
- `kg-specialist` - Knowledge Graph operations
- `spec-specialist` - Specification creation
- `coordinator` - Workflow orchestration

### Subworkflows
- `_htn-decompose` - HTN task decomposition
- `_htn-score` - Plan quality scoring
- `_htn-replan` - Replanning on failures

### Adapters
- `htn_decompose` - HTN decomposition backend
- `htn_score` - Plan scoring backend
- `htn_replan` - Replanning backend (TODO)

### Specs
- `phase-2-completion-plan.md` - Phase 2 roadmap
- `holster-spec-technical-spec-phase2.md` - Technical spec

---

## Version History

| Version | Date | Changes |
|---------|------|---------|
| 1.0 | 2026-09-04 | Initial creation |
| | | - HTN decomposition |
| | | - Plan scoring |
| | | - Replanning capabilities |
| | | - Integration with HTN subworkflows |

---

## Acceptance Criteria

### AC1: HTN Decomposition
**Given** a high-level goal and spec  
**When** htn-planner decomposes it  
**Then** returns hierarchical task tree with 5+ tasks

### AC2: Plan Scoring
**Given** a complete plan  
**When** htn-planner scores it  
**Then** returns score across 4 criteria with total percentage

### AC3: Replanning
**Given** failed tasks in a plan  
**When** htn-planner replans  
**Then** returns updated plan with minimal disruption

### AC4: Error Handling
**Given** HTN unavailable (MOCK_ERROR=1)  
**When** htn-planner executes  
**Then** returns graceful fallback, logs error

### AC5: Performance
**Given** mock adapters configured  
**When** htn-planner executes  
**Then** completes in <3s per operation

### AC6: Workflow Integration
**Given** holster-plan v2.0 workflow  
**When** htn-planner used in decomposition  
**Then** workflow completes successfully

---

## HTN Methods Library

### Standard Methods

| Method | Purpose | Tasks Generated |
|--------|---------|-----------------|
| `implement-feature` | Implement new feature | Dependencies, code, tests, docs |
| `fix-bug` | Fix a bug | Reproduce, diagnose, fix, test |
| `refactor-module` | Refactor code | Analyze, extract, update, test |
| `add-integration` | Add integration | Research, implement, test, document |
| `update-dependency` | Update packages | Check compatibility, update, test |

### Method Templates

```yaml
implement-feature:
  goal: "Implement {feature}"
  methods:
    - add-dependencies
    - implement-code
    - write-tests
    - update-docs

fix-bug:
  goal: "Fix {bug}"
  methods:
    - reproduce-bug
    - diagnose-root-cause
    - implement-fix
    - verify-fix
```

---

## Notes

- htn-planner is required by _htn-decompose, _htn-score, _htn-replan subworkflows
- HTN operations are enhancement (graceful fallback)
- Mock adapters enable fast CI/CD testing
- Phase 2D depends on htn-planner for HTN integration
- Complements kg-specialist (KG + HTN = intelligent planning)

---

## Engine Registration

**Status:** Registered  
**Entry Point:** `cli/agents/htn-planner.md`  
**Tools Declared:** `[read, write, htn_decompose, htn_score]`

To register in workflow engine config:
```yaml
agents:
  htn-planner:
    path: cli/agents/htn-planner.md
    layer: L2
    tools:
      - read
      - write
      - htn_decompose
      - htn_score
```

---

# HTN Decomposition Strategies

## Overview

Three decomposition strategies are available, auto-selected based on goal complexity:

### 1. Greedy Strategy (Low Complexity: <4 hours)

**Characteristics:**
- Single-pass recursive decomposition
- Fast execution (<30 seconds)
- All tasks sized 15-60 minutes
- Simple, predictable approach

**When to use:**
- Simple features or bug fixes
- Well-understood requirements
- <4 hours estimated effort
- <5 requirements

**Algorithm:**
1. Parse goal into 3-5 high-level tasks
2. For each task, if estimate >60 min:
   - Decompose into smaller subtasks
   - Recurse until all tasks 15-60 min
3. Return task network

---

### 2. Beam Strategy (Medium Complexity: 4-48 hours)

**Characteristics:**
- K-candidate beam search (beam_width=3)
- Generates multiple candidate decompositions
- Scores and selects top candidates
- Balanced task sizes

**When to use:**
- Medium features or enhancements
- Some uncertainty in approach
- 4-48 hours estimated effort
- 5-8 requirements

**Algorithm:**
1. Generate 2*beam_width candidate decompositions
2. Score each candidate (balance, effort)
3. Select top beam_width candidates
4. Return best decomposition

---

### 3. MCTS Strategy (High Complexity: >48 hours)

**Characteristics:**
- Monte Carlo Tree Search (100 iterations)
- UCB1 selection for exploration/exploitation
- Backpropagation of values
- Optimal for complex, uncertain goals

**When to use:**
- Complex epics or system changes
- High uncertainty or novelty
- >48 hours estimated effort
- >8 requirements

**Algorithm:**
1. Initialize root node with goal
2. For 100 iterations:
   - Selection: UCB1 to select node
   - Expansion: Generate 2-4 children
   - Simulation: Random rollout
   - Backpropagation: Update values
3. Extract best decomposition path

---

## Strategy Selection Guide

| Complexity | Hours | Requirements | Strategy |
|------------|-------|--------------|----------|
| Low | <4h | ≤5 | Greedy |
| Medium | 4-48h | 6-8 | Beam |
| High | >48h | >8 | MCTS |

---

## Output Format

Always specify which strategy was used:

```markdown
DECOMPOSITION: <GREEDY|BEAM|MCTS>

Strategy: <greedy|beam|mcts>
Complexity: <low|medium|high>
Estimated Hours: <hours>

Task Network:
- Tasks: <count>
- Depth: <levels>
- Avg Task Size: <minutes>

DECOMPOSITION: COMPLETE
```
