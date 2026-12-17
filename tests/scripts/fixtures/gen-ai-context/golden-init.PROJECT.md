# PROJECT.md — fixture-repo

## What & Why
**One-liner:** {TODO: อธิบายสั้นๆ ว่า project นี้คืออะไร ทำไมถึงมี}
**Status:** {active | maintenance | archived}
**Owner:** {TODO: ใครเป็น owner}

## Problem
- {TODO: ปัญหาที่ project นี้แก้}
- {TODO: ใครเป็น user / consumer}
- {TODO: pain point ที่เจอก่อนมี project นี้}

## Users
- {TODO: ใครใช้ project นี้}

## Requirements (Living)

### Must Have (P0)
- [ ] {TODO}

### Should Have (P1)
- [ ] {TODO}

### Nice to Have (P2)
- [ ] {TODO}
<!-- AUTO-GEN:BEGIN — Do not edit manually. Run: gen-ai-context.sh --update -->
## Architecture (Brief)

- **Stack:** Node.js >=18, Python, Go 1.22, React, Express, FastAPI
- **Entry points:** dist/index.js, npm start → node dist/index.js, pyproject.toml → foo, python -m pkg, cmd/srv/main.go, src/main.rs, src/bin/x.rs, src/main/java/App/Main.java, bin/tool

## Context Map

| Task Type | Read These First |
|-----------|-----------------|
| Documentation | `docs/` |
| CLI entry | `bin/` |
| Source code | `src/` |
| api | `api/` |
| cmd | `cmd/` |
| lib | `lib/` |
| pkg | `pkg/` |
| web | `web/` |

## Exports

### API Endpoints

```
api/crlf.py:1:@router.get("/crlf")
api/main.py:2:@app.get("/a")
api/main.py:3:@app.post("/b	x")
```

### CLI Commands

- `tool`

### npm Scripts

- `npm run start` → node dist/index.js
- `npm run build` → tsc
- `npm run test` → jest
<!-- AUTO-GEN:END -->

## Key Decisions

| Decision | เลือก | ไม่เลือก | ทำไม |
|----------|-------|---------|------|
| {TODO} | | | |

## Constraints & Gotchas

- {TODO: runtime constraints, known issues, things that will trip you up}

---

*Human sections: What & Why, Problem, Users, Requirements, Key Decisions, Constraints — review and edit as needed*
*Auto-gen sections: Architecture, Context Map, Exports — run `gen-ai-context.sh --update` to refresh*
