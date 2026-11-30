'use client'

import { useCallback, useEffect, useMemo, useState } from 'react'
import Link from 'next/link'
import {
  ArrowRight,
  CheckCircle2,
  Circle,
  PlayCircle,
  X,
} from 'lucide-react'

import { createClient } from '@/lib/supabase/client'
import { useAuth } from '@/hooks/use-auth'
import { cn } from '@/lib/utils'
import { setupVideoFor } from '@/lib/dashboard/setup-video'
import { Button } from '@/components/ui/button'

/**
 * Guided setup — video, topic tabs and a checklist on Home (BUG-013).
 *
 * ⚠️ EVERY CHECK NAMES THE WORKSPACE. RLS scopes a browser query to the
 * caller's memberships, so an agency's "do I have contacts?" would be answered
 * by the union of every client and tick the box for a workspace that has none
 * (lib/workspace/scope.ts). Each query below carries `.eq('account_id', …)`.
 *
 * Done-ness is derived from data, never stored: a checkbox somebody ticked by
 * hand drifts from reality the first time a contact is deleted.
 */

type TopicId = 'whatsapp' | 'contacts' | 'broadcasts' | 'automations' | 'team'

interface Topic {
  id: TopicId
  label: string
  title: string
  blurb: string
  steps: string[]
  href: string
  cta: string
}

const TOPICS: Topic[] = [
  {
    id: 'whatsapp',
    label: 'Connect WhatsApp',
    title: 'Connect your WhatsApp Business number',
    blurb: 'Everything else builds on a connected number.',
    steps: [
      'Open WhatsApp → Channel Settings.',
      'Choose Connect with Facebook and follow Meta’s prompts.',
      'Come back and check the status reads connected.',
    ],
    href: '/channels/whatsapp/settings',
    cta: 'Connect WhatsApp',
  },
  {
    id: 'contacts',
    label: 'Add contacts',
    title: 'Bring in the people you talk to',
    blurb: 'Add them one by one or import a CSV.',
    steps: [
      'Open Contacts.',
      'Add a contact, or import a CSV with a phone column.',
      'Tag them so you can message the right group later.',
    ],
    href: '/contacts',
    cta: 'Go to Contacts',
  },
  {
    id: 'broadcasts',
    label: 'Send a broadcast',
    title: 'Send your first broadcast',
    blurb: 'Reach a whole audience with an approved template.',
    steps: [
      'Create and get a message template approved.',
      'Pick an audience — all contacts, tags or a segment.',
      'Review and send, or schedule it.',
    ],
    href: '/channels/whatsapp/broadcasts/new',
    cta: 'New broadcast',
  },
  {
    id: 'automations',
    label: 'Automate replies',
    title: 'Let automations do the repetitive work',
    blurb: 'Welcome messages, follow-ups, routing.',
    steps: [
      'Open Automations and start from a template.',
      'Choose the trigger, then add steps.',
      'Activate it — the editor warns about anything that cannot run.',
    ],
    href: '/automations/new',
    cta: 'New automation',
  },
  {
    id: 'team',
    label: 'Invite your team',
    title: 'Bring teammates into the workspace',
    blurb: 'Assign roles so people only see what they need.',
    steps: [
      'Open Members.',
      'Invite by email and pick a role.',
      'They join with the link — no new workspace is created for them.',
    ],
    href: '/members',
    cta: 'Invite teammates',
  },
]

type Done = Record<TopicId, boolean>

const DISMISS_KEY = (accountId: string) => `c360.guidedSetup.dismissed.${accountId}`

/** One workspace-scoped "does at least one row exist?" check. */
async function exists(
  db: ReturnType<typeof createClient>,
  table: string,
  accountId: string,
  atLeast = 1,
): Promise<boolean> {
  const { count, error } = await db
    .from(table)
    .select('id', { count: 'exact', head: true })
    .eq('account_id', accountId)
  if (error) return false
  return (count ?? 0) >= atLeast
}

export function GuidedSetup() {
  const { accountId, canEditSettings } = useAuth()
  const [done, setDone] = useState<Done | null>(null)
  const [active, setActive] = useState<TopicId>('whatsapp')
  const [dismissed, setDismissed] = useState(false)

  useEffect(() => {
    if (!accountId) return
    try {
      // Syncing from an external store (localStorage) on workspace change.
      // eslint-disable-next-line react-hooks/set-state-in-effect
      setDismissed(localStorage.getItem(DISMISS_KEY(accountId)) === '1')
    } catch {
      /* storage unavailable — show the card */
    }
  }, [accountId])

  const load = useCallback(async () => {
    if (!accountId) return
    const db = createClient()
    const [whatsapp, contacts, broadcasts, automations, team] = await Promise.all([
      exists(db, 'whatsapp_config', accountId),
      exists(db, 'contacts', accountId),
      exists(db, 'broadcasts', accountId),
      exists(db, 'automations', accountId),
      // The owner is always a member, so "invited somebody" means two or more.
      exists(db, 'account_members', accountId, 2),
    ])
    setDone({ whatsapp, contacts, broadcasts, automations, team })
    // Open on the first thing still to do.
    const order: [TopicId, boolean][] = [
      ['whatsapp', whatsapp],
      ['contacts', contacts],
      ['broadcasts', broadcasts],
      ['automations', automations],
      ['team', team],
    ]
    const next = order.find(([, ok]) => !ok)
    if (next) setActive(next[0])
  }, [accountId])

  useEffect(() => {
    // Async fetch; state is set after the await, not synchronously.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    void load()
  }, [load])

  const topic = TOPICS.find((t) => t.id === active) ?? TOPICS[0]
  const video = useMemo(() => setupVideoFor(topic.id), [topic.id])
  const doneCount = done ? TOPICS.filter((t) => done[t.id]).length : 0
  const allDone = done !== null && doneCount === TOPICS.length

  // Nothing to show until we know, and nothing to nag about once finished or
  // put away. Waiting avoids a flash of an all-unticked list for a workspace
  // that is actually done.
  if (!accountId || done === null || allDone || dismissed) return null

  return (
    <section
      aria-label="Guided setup"
      className="rounded-xl border border-border bg-card"
    >
      <header className="flex items-start justify-between gap-3 border-b border-border px-4 py-3">
        <div>
          <h2 className="text-sm font-semibold text-foreground">Guided setup</h2>
          <p className="mt-0.5 text-xs text-muted-foreground">
            {doneCount} of {TOPICS.length} steps done
          </p>
        </div>
        <Button
          variant="ghost"
          size="icon-sm"
          aria-label="Hide guided setup"
          onClick={() => {
            setDismissed(true)
            try {
              localStorage.setItem(DISMISS_KEY(accountId), '1')
            } catch {
              /* session-only dismissal is fine */
            }
          }}
        >
          <X className="size-4" />
        </Button>
      </header>

      {/* Topic tabs */}
      <div
        role="tablist"
        aria-label="Setup topics"
        className="flex gap-1 overflow-x-auto border-b border-border px-3 pt-2"
      >
        {TOPICS.map((t) => (
          <button
            key={t.id}
            role="tab"
            type="button"
            aria-selected={t.id === active}
            onClick={() => setActive(t.id)}
            className={cn(
              'flex shrink-0 items-center gap-1.5 rounded-t-md border-b-2 px-3 py-2 text-xs font-medium transition-colors',
              t.id === active
                ? 'border-primary text-foreground'
                : 'border-transparent text-muted-foreground hover:text-foreground',
            )}
          >
            {done[t.id] ? (
              <CheckCircle2 className="size-3.5 text-primary" />
            ) : (
              <Circle className="size-3.5" />
            )}
            {t.label}
          </button>
        ))}
      </div>

      <div className="grid gap-4 p-4 lg:grid-cols-5">
        {/* Video */}
        <div className="lg:col-span-3">
          <div className="aspect-video overflow-hidden rounded-lg border border-border bg-muted">
            {video?.kind === 'iframe' ? (
              <iframe
                key={video.src}
                src={video.src}
                title={`${topic.title} — walkthrough`}
                loading="lazy"
                allow="fullscreen; picture-in-picture"
                referrerPolicy="strict-origin-when-cross-origin"
                className="size-full"
              />
            ) : video?.kind === 'file' ? (
              <video
                key={video.src}
                src={video.src}
                controls
                preload="metadata"
                className="size-full"
              />
            ) : (
              <div className="flex size-full flex-col items-center justify-center gap-2 text-center text-muted-foreground">
                <PlayCircle className="size-9" />
                <p className="text-xs">Walkthrough video coming soon</p>
              </div>
            )}
          </div>
        </div>

        {/* Steps + checklist */}
        <div className="space-y-4 lg:col-span-2">
          <div>
            <h3 className="text-sm font-semibold text-foreground">{topic.title}</h3>
            <p className="mt-1 text-xs text-muted-foreground">{topic.blurb}</p>
            <ol className="mt-3 list-decimal space-y-1.5 pl-4 text-xs text-foreground">
              {topic.steps.map((s) => (
                <li key={s}>{s}</li>
              ))}
            </ol>
            <Button
              size="sm"
              className="mt-3"
              nativeButton={false}
              render={<Link href={topic.href} />}
            >
              {topic.cta}
              <ArrowRight className="size-3.5" />
            </Button>
            {topic.id === 'whatsapp' && !canEditSettings && (
              <p className="mt-2 text-xs text-muted-foreground">
                Connecting a number needs an admin or owner.
              </p>
            )}
          </div>

          <ul className="space-y-1.5 border-t border-border pt-3">
            {TOPICS.map((t) => (
              <li key={t.id} className="flex items-center gap-2 text-xs">
                {done[t.id] ? (
                  <CheckCircle2 className="size-4 shrink-0 text-primary" />
                ) : (
                  <Circle className="size-4 shrink-0 text-muted-foreground" />
                )}
                <button
                  type="button"
                  onClick={() => setActive(t.id)}
                  className={cn(
                    'text-left hover:underline',
                    done[t.id] ? 'text-muted-foreground line-through' : 'text-foreground',
                  )}
                >
                  {t.label}
                </button>
              </li>
            ))}
          </ul>
        </div>
      </div>
    </section>
  )
}
