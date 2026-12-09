# C2.0 mobile: proposed endpoints → what is actually implemented

The C2.0 handoff (section 9) lists proposed `/api/v1/...` endpoints and says
they "must be reconciled against existing Converse360 services". This is
that reconciliation. **No `/api/v1` mobile BFF was built.** The app calls the
same routes the web dashboard uses, so web and mobile cannot drift apart on
permissions.

There are two kinds of access:

- **API**: `apps/api` routes, Supabase JWT in `Authorization: Bearer`, the
  active workspace resolved server-side (`auth/active-workspace.ts`).
  Prisma bypasses RLS, so every route scopes by `account_id` itself.
- **Direct**: Supabase PostgREST from the phone, under RLS. RLS allows
  every workspace the user is a member of, so each query also filters
  `account_id` (see `apps/web/src/lib/workspace/scope.ts`).

| Proposed in the handoff | Implemented as | Kind |
|---|---|---|
| `GET /api/v1/me/workspaces` | `GET /account/workspaces`, `POST /account/workspaces/active`, `GET /account/my-access` (role view + capabilities) | API |
| `GET /api/v1/dashboard/summary` | Computed on the phone from `conversations` / `contacts` counts; `GET /insights/response-times`, `GET /insights/csat` | Direct + API |
| `GET /api/v1/team/users` | `GET /account/members` | API |
| `POST /api/v1/team/invitations` | `POST /account/invitations` (seat limit enforced by `@RequiresEntitlement('team_members')`) | API |
| `PATCH /api/v1/team/users/{id}` | `PATCH /account/members/:userId` (role), `PUT …/capabilities`, `POST …/suspend` (moves open chats), `POST …/reactivate`, `DELETE …`. Each writes `account_audit_events` | API |
| Departments / inbox scope | `GET/POST /account/departments`, `PATCH/DELETE /account/departments/:id`, `PUT /account/members/:userId/scope`; chats move by updating `conversations.department_id` (migration 117, RLS-enforced) | API + Direct |
| `GET /api/v1/conversations` | `conversations` filtered by `account_id` | Direct |
| `POST /api/v1/conversations/{id}/messages` | `POST /whatsapp/send`, `/instagram/send`, `/web/send` (per channel) | API |
| `POST /api/v1/conversations/{id}/assignments` | `conversations.assigned_agent_id` update (also `priority`, migration 116) | Direct |
| `GET /api/v1/campaigns` | `broadcasts` filtered by `account_id` | Direct |
| `POST /api/v1/campaigns` | `POST /whatsapp/broadcasts` (draft and submit are one step; it lands `pending_approval` when policy requires) | API |
| `POST /api/v1/campaigns/{id}/submit` | Same call as above. Preflight: `POST /whatsapp/broadcasts/preflight` (migration 115) | API |
| `POST /api/v1/campaigns/{id}/approve` | `POST /whatsapp/broadcast-approvals/:id/approve` and `/reject`; policy `GET/PUT /whatsapp/broadcast-approvals/policy`; approvers `GET …/approvers` | API |
| (not in the handoff) pause / resume / cancel | `POST /whatsapp/broadcasts/:id/pause`, `/resume`, `/cancel` | API |
| `GET /api/v1/campaigns/{id}/metrics` | `GET /whatsapp/broadcasts/:id` (counts written by webhook status events; nothing inferred) | API |
| `GET /api/v1/templates` | `message_templates` filtered by `account_id` | Direct |
| `GET /api/v1/audiences/{id}/eligibility` | `POST /whatsapp/broadcasts/preflight`: matched, minus no phone, opted out and duplicate numbers | API |
| `GET /api/v1/billing/subscription` | `GET /onboarding` (standing, plan, trial) | API |
| Invoices / payment history | `GET /subscription/payments` (admin+): plan receipts (migration 118) and AI credit top-ups | API |
| `POST /api/v1/billing/checkout-sessions` | Not on mobile. Checkout opens the web (`/pricing`); autopay via `POST /subscription/razorpay/autopay/enable` / `disable` | API (web) |
| `GET /api/v1/account/health` | `GET /whatsapp/config` plus the phone's own checks | API |
| `POST /api/v1/support/tickets` | `POST /support/tickets`, `GET /support/tickets`, `POST /support/tickets/:n/comments` | API |
| AI credits | `GET /ai/credits`, `GET /ai/credits/ledger` | API |
| AI model catalogue (Converse 01–06) | `GET /ai/catalog` (names, taglines, availability for this plan; never the backing model) | API |
| AI draft | `POST /ai/draft` (fills the composer only; the agent sends) | API |

## What the handoff's contract requirements map to

- **Tenant scope on every query**: route-level `account_id` filters (API) and
  explicit `account_id` filters on top of RLS (direct).
- **Idempotency on writes**: campaign approval and pause/resume are
  conditional UPDATEs on the current status, so a double tap acts once.
  Broadcast fan-out uses stable BullMQ `jobId`s plus a status re-check. There
  is no general `Idempotency-Key` header.
- **Consistent errors**: API errors are `{ error, code? }` JSON with the HTTP
  status. This is not RFC 7807.
- **OpenAPI**: `docs/openapi.json` (3.0.3), regenerated with
  `npm run openapi` in `apps/api`. It is built from Nest's own route
  metadata, not `@nestjs/swagger`, so it lists every route with its method,
  path parameters, credential (member JWT, API key, internal secret or
  none) and the role or API scope it requires. Request and response bodies
  are left open: the API validates by hand rather than with DTO classes, so
  there is nothing truthful to generate them from. The tables above are
  the reference for bodies.
