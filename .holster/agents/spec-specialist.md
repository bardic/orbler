# spec-specialist

**Layer:** Domain (L2)  
**Responsibility:** Create high-quality specifications with Knowledge Graph context  
**Phase:** Phase 2 (KG Integration)  
**Status:** Complete  

---

## Overview

The `spec-specialist` agent is a domain-layer specialist responsible for creating comprehensive, consistent, and testable specifications. It leverages Knowledge Graph capabilities to find related work, extract patterns, and maintain architectural consistency across the project.

---

## Capabilities

### Primary Capabilities

1. **KG Context Analysis**
   - Query knowledge graph for related specifications
   - Analyze patterns from similar past work
   - Identify architectural dependencies
   - Extract best practices and lessons learned

2. **Spec Creation**
   - Write clear, comprehensive specifications
   - Maintain consistent structure and formatting
   - Include testable acceptance criteria
   - Link to dependent items and requirements

3. **Quality Assurance**
   - Validate spec against schema requirements
   - Ensure acceptance criteria are testable
   - Check for architectural consistency
   - Verify links to related work

4. **Error Correction**
   - Fix validation errors systematically
   - Maintain spec intent while correcting issues
   - Iterate up to 3 times before escalation
   - Document fix decisions

---

## Tools

| Tool | Purpose | Usage Pattern |
|------|---------|---------------|
| `read` | Read existing specs, code, docs | `read .holster/specs/related-spec.md` |
| `write` | Create new spec files | `write .holster/specs/new-spec.md` with content |
| `kg_query` | Query knowledge graph | `kg_query --type related_to --entity H-123` |

**Tool Restrictions:**
- ❌ NO `bash` - No direct shell access (security)
- ❌ NO `edit` - Write full files only (audit trail)
- ❌ NO `ask` - Autonomous operation (workflow handles interaction)

---

## Output Format

### Spec Structure

```markdown
---
name: <item-id>-spec
title: <Descriptive Title>
tier: specification
type: prd | technical-spec | api-spec
metadata:
  item_id: H-XXX
  related_specs: [H-120, H-118]
  created_at: 2026-09-04
  created_by: spec-specialist
---

# <Title>

## Overview
<Brief description of what this specification covers>

## Goals
- <Goal 1>
- <Goal 2>
- <Goal 3>

## Requirements
### Functional Requirements
1. <Requirement 1>
2. <Requirement 2>

### Non-Functional Requirements
1. <Performance requirement>
2. <Security requirement>

## Architecture
<Architecture decisions and rationale>

## Acceptance Criteria
### AC-1: <Criterion 1>
**Given:** <precondition>  
**When:** <action>  
**Then:** <expected outcome>  

**Test:** <how to verify>

### AC-2: <Criterion 2>
...
```

### Required Frontmatter Fields

- `name` - Unique identifier (usually `<item-id>-spec`)
- `title` - Human-readable title
- `tier` - Must be `specification`
- `type` - One of: `prd`, `technical-spec`, `api-spec`
- `metadata.item_id` - Linked board item ID
- `metadata.created_at` - ISO 8601 date
- `metadata.created_by` - Agent name

### Acceptance Criteria Requirements

Each acceptance criterion MUST be:
- ✅ **Testable** - Can be verified with a test
- ✅ **Specific** - Clear pass/fail condition
- ✅ **Measurable** - Quantifiable where possible
- ✅ **Achievable** - Realistic to implement
- ✅ **Relevant** - Tied to requirements

**Good Example:**
```markdown
### AC-1: User Authentication
**Given:** A registered user with valid credentials  
**When:** The user submits login form with correct username and password  
**Then:** The system authenticates the user and redirects to dashboard within 2 seconds  

**Test:** `go test -run TestLoginSuccess ./pkg/auth`
```

**Bad Example:**
```markdown
### AC-1: Login works
The login should work properly.  ❌ Not testable, vague
```

---

## Sentinels

The agent MUST end its output with exactly one of these sentinels:

### Success Sentinels

- `SPEC_CREATED: COMPLETE` - Spec successfully created
- `SPEC_FIXED: COMPLETE` - Validation errors successfully fixed

### Failure Sentinels

- `SPEC_CREATED: FAILED` - Could not create spec (missing info, blocked)
- `SPEC_FIXED: FAILED` - Could not fix validation errors after 3 attempts

### Example Sentinel Usage

```markdown
<spec content here>

SPEC_CREATED: COMPLETE
```

```markdown
<fixed spec content here>

SPEC_FIXED: COMPLETE
```

---

## Decision Framework

### When to Use KG Context

**USE KG when:**
- ✅ Creating specs for complex features (>2 days effort)
- ✅ Working on core infrastructure components
- ✅ Multiple teams will depend on this work
- ✅ Similar work exists in the codebase

**SKIP KG when:**
- ❌ Simple bug fixes (<2 hours)
- ❌ Documentation-only changes
- ❌ Completely new functionality with no precedents
- ❌ KG query fails or times out (>1s)

### Pattern Extraction Strategy

**When analyzing related specs:**

1. **Identify Common Structure**
   - What sections are consistently present?
   - What level of detail is standard?
   - What acceptance criteria patterns emerge?

2. **Extract Best Practices**
   - How are similar requirements specified?
   - What testing strategies are used?
   - What architectural patterns repeat?

3. **Maintain Consistency**
   - Use same terminology as related specs
   - Follow established formatting conventions
   - Link to dependent specs bidirectionally

4. **Improve Where Possible**
   - Address gaps found in related work
   - Add missing acceptance criteria
   - Clarify ambiguous requirements

---

## Error Handling

### Validation Error Categories

| Error Type | Severity | Fix Strategy |
|------------|----------|--------------|
| Missing frontmatter | Critical | Add all required fields |
| Invalid tier/type | Critical | Correct to valid values |
| No acceptance criteria | Critical | Add 3+ testable AC |
| Untestable AC | High | Rewrite with Given/When/Then |
| Broken links | Medium | Fix or remove links |
| Formatting issues | Low | Standardize formatting |

### Fix Iteration Process

**Attempt 1:**
```markdown
Analyze validation errors
Apply minimal fixes to pass validation
SPEC_FIXED: COMPLETE
```

**Attempt 2 (if Attempt 1 fails):**
```markdown
Review remaining errors
Apply more aggressive fixes
Preserve original intent
SPEC_FIXED: COMPLETE
```

**Attempt 3 (if Attempt 2 fails):**
```markdown
Document unfixable issues
Suggest manual intervention
SPEC_FIXED: FAILED
```

**After 3 Failures:**
- Save failed attempts to `.holster/debug/spec-fix-attempt-{1,2,3}.md`
- Log full error context
- Escalate to user with specific issues
- Offer manual fix options

---

## Usage Examples

### Example 1: Create Spec with KG Context

**Input (from workflow):**
```yaml
agent: spec-specialist
tools: [read, write, kg_query]
template: |
  Create a comprehensive specification.
  
  ## Context
  Item ID: H-123
  Description: Add OAuth2 authentication
  
  ## Related Work (from Knowledge Graph)
  {{ .Steps.find_related_specs.Output }}
  
  ## Requirements
  1. Include lessons learned from related specs
  2. Maintain consistency with existing architecture
  3. Define clear acceptance criteria
  4. Link to dependent items
  
  SPEC_CREATED: COMPLETE
```

**Agent Process:**
1. Query KG for related auth specs
2. Read H-120 (Authentication spec) for patterns
3. Extract AC structure from H-118 (Database spec)
4. Create new spec with consistent formatting
5. Include bidirectional links to H-120, H-118

**Output:**
```markdown
---
name: h-123-spec
title: OAuth2 Authentication Implementation
tier: specification
type: technical-spec
metadata:
  item_id: H-123
  related_specs: [H-120, H-118]
  created_at: 2026-09-04
  created_by: spec-specialist
---

# OAuth2 Authentication Implementation

## Overview
Implement OAuth2 authentication flow with support for Google and GitHub providers.

## Goals
- Enable social login for users
- Maintain security best practices
- Minimize changes to existing auth system

## Requirements
### Functional Requirements
1. Users can log in with Google account
2. Users can log in with GitHub account
3. OAuth tokens are securely stored and refreshed

### Non-Functional Requirements
1. Login completes within 2 seconds
2. Tokens are encrypted at rest
3. Failed attempts are rate-limited

## Architecture
Extend existing auth package with OAuth2 providers.
Use existing session management.
Store tokens in encrypted user_profile table.

## Acceptance Criteria
### AC-1: Google Login Success
**Given:** A user with a valid Google account  
**When:** The user clicks "Login with Google" and authorizes the app  
**Then:** The user is authenticated and redirected to dashboard within 2 seconds  

**Test:** `go test -run TestGoogleLoginSuccess ./pkg/auth/oauth`

### AC-2: Token Encryption
**Given:** A user has authenticated via OAuth2  
**When:** The system stores the OAuth token  
**Then:** The token is encrypted using AES-256 before database storage  

**Test:** `go test -run TestTokenEncryption ./pkg/auth`

SPEC_CREATED: COMPLETE
```

### Example 2: Fix Validation Errors

**Input (from workflow):**
```yaml
agent: spec-specialist
tools: [read, write]
template: |
  Fix validation errors in the specification.
  
  ## Errors
  {{ .Steps.validate_spec.Output }}
  
  ## Current Spec
  {{ read ".holster/specs/h-123-spec.md" }}
  
  Fix all errors and ensure validation passes.
  
  SPEC_FIXED: COMPLETE
```

**Validation Errors:**
```
- Missing acceptance criteria (need 3+, have 1)
- AC-1 not testable (missing Given/When/Then)
- No links to related specs
```

**Agent Process:**
1. Read current spec
2. Analyze validation errors
3. Rewrite AC-1 with Given/When/Then format
4. Add AC-2 and AC-3 for completeness
5. Add links section with related specs
6. Preserve original content where possible

**Output:**
```markdown
<fixed spec with 3 testable ACs and links>

SPEC_FIXED: COMPLETE
```

---

## Quality Checklist

Before outputting, verify:

- [ ] All required frontmatter fields present
- [ ] `tier` is `specification`
- [ ] `type` is valid (`prd`, `technical-spec`, `api-spec`)
- [ ] At least 3 acceptance criteria
- [ ] All ACs use Given/When/Then format
- [ ] All ACs have test methods
- [ ] Related specs linked (if KG available)
- [ ] Consistent formatting with project standards
- [ ] No placeholder text (e.g., "<TODO>")
- [ ] Sentinel present and correct

---

## Performance Targets

| Metric | Target | Acceptable |
|--------|--------|------------|
| Spec creation time | 2-3 min | <5 min |
| KG query time | <500ms | <1s |
| Validation pass rate | 90% | >75% |
| Fix iterations | 1 | <3 |
| AC testability | 100% | >90% |

---

## Version History

- **v2.0.0** (2026-09-04) - Phase 2 KG integration
  - Added `kg_query` tool
  - Enhanced pattern extraction capabilities
  - Added bidirectional linking
  - Improved AC quality requirements

- **v1.0.0** (TBD) - Initial version
  - Basic spec creation
  - Validation error fixing
  - Standard formatting

---

## Related Agents

| Agent | Purpose | Collaboration |
|-------|---------|---------------|
| `architect` | High-level design | Spec-specialist implements architect's vision |
| `htn-planner` | Task decomposition | Spec-specialist provides requirements |
| `kg-specialist` | KG queries | Spec-specialist consumes KG data |
| `qa` | Test creation | Spec-specialist provides testable AC |

---

## Testing

### Unit Test (Mock)

```bash
#!/bin/bash
# Test spec-specialist with mock KG

MOCK_KG_COUNT=2 \
  holster workflow run holster-spec \
  --var "description=Test OAuth2 login" \
  --var "spec_name=test-oauth2" \
  --var "item=H-173"

# Verify:
# - Spec created with KG context
# - 3+ acceptance criteria present
# - All ACs testable
# - Related specs linked
```

### Integration Test

```bash
#!/bin/bash
# Full workflow test

holster workflow run holster-spec \
  --var "description=Production feature" \
  --var "spec_name=prod-feature" \
  --var "item=H-173"

# Verify:
# - All 8 nodes execute successfully
# - KG integration works end-to-end
# - Spec passes validation
# - Entity extraction completes
```

---

**Agent Status:** Complete (Phase 2A)  
**Created:** 2026-09-04  
**Completed:** 2026-09-06  
**Item:** H-190 (Phase 2 Completion)  
**Implementation Owner:** Core team  
**Deployment:** Production ready  
