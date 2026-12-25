---
name: prp-design
description: Generate technical design document from PRD as optional reference (not in workflow)
metadata:
  short-description: design
---

> **Arguments:** this tool does not fill in `$ARGUMENTS`. Wherever this skill says `$ARGUMENTS`, use the text given when the skill was invoked; if none was given, use the request in the conversation, or ask. A reference such as `prp-plan <arguments>` means: run the `prp-plan` skill with those arguments.

---

## Mission

Generate technical design document from PRD as **optional reference material** (not in critical workflow path).

Design Doc = Architecture blueprint for complex features. Simple features can skip directly to Plan.

**Key Principle**: Design Doc is a **support tool**, not a gate. Workflow remains PRD → Plan → Implement.

---

## Phase 1: Load Context

1. **Read PRD**: Extract problem statement, solution approach, technical approach, constraints
2. **Validate PRD**: Must be final merged PRD (not draft). Check for `.prp-output/prds/{name}-prd.md` (no suffix)
3. **Extract Feature Name**: Derive from PRD filename for design doc naming

---

## Phase 2+3: Explore Codebase & Research (Parallel)

**Spawn exploration and research agents in parallel** using the Agent tool. These phases are independent — codebase patterns and external research can run simultaneously.

**If Agent tool is available**, spawn ALL agents in a **SINGLE message**:

**Agent 1 — Codebase Architecture** (explore existing patterns):
```
Agent(
  subagent_type="codebase-explorer",
  description="Explore architecture for {feature}",
  prompt="Explore the codebase to find patterns relevant to: {feature from PRD}

DISCOVER:
1. Architecture Patterns - project structure, module organization, dependency injection
2. API Conventions - REST/GraphQL endpoints, request/response formats, auth patterns
3. Database Patterns - ORM usage, migration patterns, query patterns, transactions
4. Component Patterns (if frontend) - component hierarchy, state management, routing
5. Integration Points - external services, message queues, caching, storage

Return actual code examples with file:line references."
)
```

**Agent 2 — Technical Research** (external documentation and best practices):
```
Agent(
  subagent_type="web-researcher",
  description="Research tech stack for {feature}",
  prompt="Research technical documentation and best practices for: {feature from PRD}

Search for:
1. Official documentation for technologies mentioned in PRD (match project versions)
2. Architecture patterns: industry best practices for similar problems
3. Trade-offs: performance vs maintainability, complexity vs flexibility
4. Security considerations: OWASP guidelines, auth/authz patterns, data validation
5. Scalability: caching strategies, database indexing, async processing

For each finding, format as: [URL] - KEY_INSIGHT - TRADE_OFF
Include version-specific gotchas and deprecation warnings."
)
```

**Agent 3 — Security Research** (if PRD involves auth, user input, or data storage):
```
Agent(
  subagent_type="web-researcher",
  description="Research security for {feature}",
  prompt="Research security best practices for: {feature from PRD}

Focus on:
- OWASP Top 10 relevant to this feature
- Auth/authz patterns for the project's tech stack
- Data validation and sanitization approaches
- Encryption and secrets management

Return actionable recommendations with references."
)
```

After all agents complete, merge their findings:
- Codebase patterns with **file:line references** to actual code
- External research with **URLs and version numbers**
- Security research with **OWASP references**

**If Agent tool is NOT available**, fall back to sequential:
1. Use single Explore agent for codebase patterns
2. Use WebSearch sequentially for each research category

---

## Phase 4: Design Architecture

Create comprehensive technical design:

### 4.1 System Architecture

**ASCII Diagram** showing components, data flow, external dependencies, integration points.

Example:
```
┌─────────────┐      ┌──────────────┐      ┌─────────────┐
│   Client    │─────▶│   API        │─────▶│  Database   │
│  (React)    │      │  (Fastify)   │      │ (Postgres)  │
└─────────────┘      └──────────────┘      └─────────────┘
                            │
                            ▼
                     ┌──────────────┐
                     │    Redis     │
                     │   (Cache)    │
                     └──────────────┘
```

### 4.2 API Contracts

Define request/response schemas using project conventions.

### 4.3 Database Schema

**New tables or schema changes** with SQL + migration strategy.

### 4.4 Sequence Diagrams

Critical user flows using Mermaid.

### 4.5 Component Hierarchy (Frontend)

Component tree if frontend changes.

### 4.6 Data Flow

ASCII diagram showing data transformations.

---

## Phase 5: Technical Decisions

Document key decisions with rationale:

| Decision | Choice | Alternatives | Rationale | Trade-offs |
|----------|--------|--------------|-----------|------------|
| {Decision} | {Choice} | {Alternatives} | {Why} | {Trade-offs} |

---

## Phase 6: Non-Functional Requirements

### Performance
- Response time targets (p50, p95, p99)
- Throughput requirements
- Caching strategy
- Database query optimization

### Security
- Authentication/Authorization
- Input validation
- SQL injection prevention
- XSS prevention
- CSRF protection
- Rate limiting

### Scalability
- Horizontal scaling approach
- Database sharding (if needed)
- Caching layers
- Async processing
- Load balancing

### Monitoring
- Key metrics to track
- Logging strategy
- Error tracking
- Performance monitoring

---

## Phase 7: Migration Strategy

**If modifying existing feature:**

1. **Backward Compatibility**: How to support old and new versions
2. **Data Migration**: Scripts needed, rollback plan
3. **Feature Flags**: Gradual rollout strategy
4. **Rollback Plan**: How to revert if issues occur

---

## Phase 8: Generate Design Doc

### Artifact Naming (Timestamp Format)

**Generate timestamp**:
```bash
TIMESTAMP=$(date +%Y%m%d-%H%M)
```

**Check for existing files**:
```bash
# Look for existing files with same base name
ls .prp-output/designs/{feature}-design-*.md 2>/dev/null
```

**Output path**: `.prp-output/designs/{feature}-design-codex-{TIMESTAMP}.md`

Example: `auth-feature-design-codex-20260210-1430.md`

Create directory: `mkdir -p .prp-output/designs`

> **Note**: Uses `-codex` suffix to identify which tool produced the design doc (consistent with multi-agent review naming). Multiple tools can create design docs with different tool suffixes for comparison.

### Design Doc Template

````markdown
---
source-prd: .prp-output/prds/{feature}-prd.md
created: {timestamp}
status: reference
tool: agents
---

# {Feature Name} - Technical Design

## Overview

**Problem**: {One-line problem from PRD}
**Solution**: {One-line solution from PRD}
**Complexity**: {LOW/MEDIUM/HIGH}

## System Architecture

{ASCII diagram showing components and data flow}

**Components:**
- **{Component 1}**: {Responsibility}
- **{Component 2}**: {Responsibility}

**External Dependencies:**
- {Service 1}: {Purpose}
- {Service 2}: {Purpose}

## API Contracts

### Endpoint 1: {Method} {Path}

**Request:**
```typescript
{Request schema}
```

**Response:**
```typescript
{Response schema}
```

**Validation:**
- {Validation rule 1}
- {Validation rule 2}

**Error Cases:**
| Status | Error Code | Description |
|--------|------------|-------------|
| 400 | INVALID_INPUT | {Description} |
| 401 | UNAUTHORIZED | {Description} |

## Database Schema

### New Tables

```sql
{CREATE TABLE statements}
```

### Modified Tables

```sql
{ALTER TABLE statements}
```

### Indexes

```sql
{CREATE INDEX statements}
```

**Migration Strategy:**
1. {Step 1}
2. {Step 2}

**Rollback Plan:**
1. {Step 1}
2. {Step 2}

## Sequence Diagrams

### Flow 1: {Flow Name}

```mermaid
{Sequence diagram}
```

### Flow 2: {Flow Name}

```mermaid
{Sequence diagram}
```

## Component Hierarchy

{If frontend, show component tree}

**State Management:**
- {Approach and rationale}

**Data Fetching:**
- {Approach and rationale}

## Data Flow

{ASCII diagram showing data transformations}

**Input Validation:**
- {Layer 1}: {What validates}
- {Layer 2}: {What validates}

**Error Handling:**
- {Layer 1}: {How handles}
- {Layer 2}: {How handles}

## Technical Decisions

| Decision | Choice | Alternatives | Rationale | Trade-offs |
|----------|--------|--------------|-----------|------------|
| {Decision 1} | {Choice} | {Alternatives} | {Why} | {Trade-offs} |
| {Decision 2} | {Choice} | {Alternatives} | {Why} | {Trade-offs} |

## Security Considerations

**Authentication:**
- {Approach}

**Authorization:**
- {Approach}

**Input Validation:**
- {Where and how}

**Known Vulnerabilities:**
- {Vulnerability}: {Mitigation}

## Performance

**Targets:**
- p50: {target}
- p95: {target}
- p99: {target}

**Caching Strategy:**
- {What to cache}
- {TTL strategy}
- {Invalidation strategy}

**Database Optimization:**
- {Indexes}
- {Query patterns}
- {Connection pooling}

**Bottlenecks:**
- {Potential bottleneck 1}: {Mitigation}
- {Potential bottleneck 2}: {Mitigation}

## Scalability

**Horizontal Scaling:**
- {Approach}

**Stateless Design:**
- {How achieved}

**Async Processing:**
- {What runs async}
- {Queue/worker setup}

**Database Scaling:**
- {Read replicas}
- {Sharding strategy if needed}

## Monitoring & Observability

**Key Metrics:**
- {Metric 1}: {What it measures}
- {Metric 2}: {What it measures}

**Logging:**
- {What to log}
- {Log levels}
- {Structured logging format}

**Alerts:**
- {Alert 1}: {Threshold}
- {Alert 2}: {Threshold}

**Tracing:**
- {Distributed tracing approach if applicable}

## Migration Strategy

**Deployment Steps:**
1. {Step 1}
2. {Step 2}

**Feature Flags:**
- {Flag name}: {Purpose}

**Rollback Plan:**
1. {Step 1}
2. {Step 2}

**Data Migration:**
- {Scripts needed}
- {Validation checks}

## Open Questions

- [ ] {Technical question 1}
- [ ] {Technical question 2}

## References

**Codebase Patterns:**
- [{File}:{Line}]({path}) - {Pattern description}

**External Documentation:**
- [{Title}]({URL}) - {Key insight}

---

*This is a reference document. It does not block the workflow. PRD → Plan → Implement remains the critical path.*

*Generated: {timestamp}*
*Tool: Claude Code (multi-agent)*
````

---

## Phase 9: Output Summary

Report:

```markdown
## Design Doc Created

**File**: `.prp-output/designs/{name}-design-codex-{TIMESTAMP}.md` (REFERENCE ONLY)

### Summary

**Feature**: {Name}
**Complexity**: {LOW/MEDIUM/HIGH}
**Components**: {Count}
**API Endpoints**: {Count}
**Database Changes**: {New tables + Modified tables}

### Key Design Decisions

1. {Decision 1}: {Choice} - {Rationale}
2. {Decision 2}: {Choice} - {Rationale}
3. {Decision 3}: {Choice} - {Rationale}

### Security Considerations

- {Consideration 1}
- {Consideration 2}

### Performance Targets

- p95 latency: {target}
- Throughput: {target}

### Next Steps

This is a **reference document**. Workflow continues as:

1. Use this design doc as reference (optional)
2. Create Plan from PRD: `prp-plan .prp-output/prds/{name}-prd.md`
3. Implement from Plan

**Design Doc does NOT block workflow** - implementer can reference it for architecture guidance.
```

---

## Success Criteria

- **ARCHITECTURE_CLEAR**: System components and data flow are visualized
- **API_DEFINED**: Request/response contracts are specified
- **DATABASE_DESIGNED**: Schema changes with migration strategy
- **SECURITY_ADDRESSED**: Auth, validation, and vulnerabilities considered
- **PERFORMANCE_PLANNED**: Targets and optimization strategies defined
- **DECISIONS_DOCUMENTED**: Key choices with rationale and trade-offs
- **REFERENCE_ONLY**: Clearly marked as support material, not workflow gate
