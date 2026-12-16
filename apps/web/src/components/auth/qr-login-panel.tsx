"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { QRCodeSVG } from "@/lib/vendor/qrcode-react";

import { createClient } from "@/lib/supabase/client";
import { Button } from "@/components/ui/button";

type Phase = "loading" | "ready" | "signing-in" | "expired" | "error";

interface Props {
  /** Where to go once the session exists (same seam as the password form). */
  destination: string;
  onError?: (message: string) => void;
}

/** The Converse360 "C" (same path as app/icon.tsx) on a white rounded plate
 *  with a green ring, drawn in the middle of the QR. A data URI, so it needs
 *  no extra request and no CSP change (img-src allows data:). */
const QR_LOGO =
  "data:image/svg+xml;utf8," +
  encodeURIComponent(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 110 110">' +
      '<rect x="3" y="3" width="104" height="104" rx="26" fill="#fff" stroke="#00ac55" stroke-width="6"/>' +
      '<g transform="translate(55 55) scale(0.62) translate(-204 -340.6)">' +
      '<path fill="#00ac55" d="M207.71,390.05c-6.86,0-13.18-1.24-18.97-3.73-5.79-2.49-10.85-5.96-15.18-10.42-4.33-4.46-7.7-9.69-10.1-15.69-2.4-6-3.6-12.56-3.6-19.68s1.18-13.7,3.54-19.74c2.36-6.05,5.7-11.27,10.03-15.69,4.33-4.42,9.41-7.85,15.24-10.29,5.83-2.44,12.18-3.67,19.04-3.67s13.01,1.16,18.46,3.47c5.44,2.32,10.05,5.38,13.83,9.2,3.77,3.82,6.47,8,8.1,12.54l-15.69,7.33c-1.8-4.8-4.85-8.77-9.13-11.9-4.29-3.13-9.48-4.7-15.56-4.7s-11.3,1.42-15.89,4.25c-4.59,2.83-8.15,6.73-10.68,11.7-2.53,4.97-3.79,10.8-3.79,17.49s1.26,12.54,3.79,17.56c2.53,5.02,6.09,8.94,10.68,11.77,4.59,2.83,9.880,4.24,15.89,4.24s11.28-1.56,15.56-4.69c4.29-3.13,7.33-7.09,9.13-11.9l15.69,7.33c-1.63,4.55-4.330,8.73-8.1,12.54-3.770,3.82-8.38,6.88-13.83,9.2-5.450,2.32-11.6,3.47-18.46,3.47Z"/>' +
      "</g></svg>",
  );

/**
 * Sign in by scanning with the phone app. The QR carries `c360qr:<id>:<secret>`;
 * the secret is the credential, and it is only ever worth something once a
 * signed-in phone approves it. The token the poll finally returns is a
 * one-time Supabase magic-link hash, exchanged for this browser's OWN session.
 */
const QR_STEPS = [
  "Open Converse360 on your phone",
  "Go to More → Scan QR to sign in on web",
  "Point the camera at this code",
];

export function QrLoginPanel({ destination, onError }: Props) {
  const [phase, setPhase] = useState<Phase>("loading");
  const [code, setCode] = useState<string | null>(null);
  // Bumped to request a fresh QR; effects key off it.
  const [attempt, setAttempt] = useState(0);
  const cancelled = useRef(false);

  const fail = useCallback(
    (message: string) => {
      setPhase("error");
      onError?.(message);
    },
    [onError],
  );

  useEffect(() => {
    cancelled.current = false;
    let timer: ReturnType<typeof setTimeout> | undefined;

    async function run() {
      setPhase("loading");
      setCode(null);
      let id: string;
      let secret: string;
      let pollSecret: string;
      let expiresIn: number;
      try {
        const res = await fetch("/api/public/qr-login/start", {
          method: "POST",
        });
        if (!res.ok) throw new Error(String(res.status));
        ({ id, secret, pollSecret, expiresIn } = await res.json());
      } catch {
        if (!cancelled.current) fail("Could not create a QR code. Try again.");
        return;
      }
      if (cancelled.current) return;
      setCode(`c360qr:${id}:${secret}`);
      setPhase("ready");

      const deadline = Date.now() + expiresIn * 1000;
      const poll = async () => {
        if (cancelled.current) return;
        if (Date.now() > deadline) {
          setPhase("expired");
          return;
        }
        try {
          // POST with a JSON body: the secret must not travel in a URL
          // (access logs, proxies, Referer). The rewrite is method-agnostic.
          const res = await fetch("/api/public/qr-login/status", {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify({ id, secret: pollSecret }),
            cache: "no-store",
          });
          if (res.ok) {
            const body = await res.json();
            if (body.status === "approved") {
              setPhase("signing-in");
              const { error } = await createClient().auth.verifyOtp({
                token_hash: body.tokenHash,
                type: "magiclink",
              });
              if (error) return fail(error.message);
              // Full load: the proxy and every account-keyed cache must see
              // the new session from scratch.
              window.location.assign(destination);
              return;
            }
            if (body.status === "expired") {
              setPhase("expired");
              return;
            }
          }
        } catch {
          // Transient: keep polling until the deadline.
        }
        timer = setTimeout(poll, 2000);
      };
      timer = setTimeout(poll, 2000);
    }

    void run();
    return () => {
      cancelled.current = true;
      if (timer) clearTimeout(timer);
    };
  }, [attempt, destination, fail]);

  return (
    <div className="flex flex-col items-center gap-4">
      <div className="flex h-56 w-56 items-center justify-center rounded-xl border bg-white p-3">
        {code && phase === "ready" ? (
          <QRCodeSVG
            value={code}
            size={200}
            // H (30% recovery) because the logo covers the centre modules;
            // `excavate` removes the modules under it instead of drawing on
            // top, so phones still read the code.
            level="H"
            imageSettings={{
              src: QR_LOGO,
              width: 46,
              height: 46,
              excavate: true,
            }}
          />
        ) : (
          <p className="px-4 text-center text-sm text-neutral-600">
            {phase === "loading" && "Creating QR code…"}
            {phase === "signing-in" && "Approved. Signing you in…"}
            {phase === "expired" && "This QR code expired."}
            {phase === "error" && "Something went wrong."}
          </p>
        )}
      </div>
      {phase === "expired" || phase === "error" ? (
        <Button variant="outline" onClick={() => setAttempt((n) => n + 1)}>
          Show a new QR code
        </Button>
      ) : (
        <div className="flex w-full flex-col gap-3">
          <h2 className="text-base font-semibold">Scan to log in</h2>
          <ol className="space-y-3">
            {QR_STEPS.map((step, i) => (
              <li key={step} className="flex items-start gap-3 text-sm">
                <span
                  aria-hidden
                  className="flex h-6 w-6 shrink-0 items-center justify-center rounded-full border text-xs font-medium"
                >
                  {i + 1}
                </span>
                <span className="pt-0.5">{step}</span>
              </li>
            ))}
          </ol>
          <details className="text-sm text-muted-foreground">
            <summary className="w-fit cursor-pointer font-medium text-foreground underline underline-offset-4">
              Need help?
            </summary>
            <ul className="mt-2 list-disc space-y-1 pl-5">
              <li>Update the Converse360 app to the latest version.</li>
              <li>Make sure you are signed in on your phone.</li>
              <li>The code refreshes after a short time. Press “Show a new QR code” if it expires.</li>
            </ul>
          </details>
        </div>
      )}
    </div>
  );
}
