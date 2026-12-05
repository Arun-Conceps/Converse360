/**
 * Settings → Plan & billing → Autopay.
 *
 * ONE SWITCH, TWO WAYS TO PAY:
 *   OFF (manual pay) — the owner pays each period from /pricing.
 *   ON  (autopay)    — a Razorpay card / UPI mandate charges every cycle.
 *
 * Turning it ON opens Razorpay Checkout to authorise the mandate. If the
 * workspace is already paid or trialling until a date, nothing is charged
 * now — the first charge falls on that date (the API decides; see
 * `AutopayService.enable`). Turning it OFF cancels the mandate and keeps
 * the period already paid for.
 *
 * The switch shows what the SERVER says, never what was clicked: a mandate
 * is only "on" once Razorpay has authorised it, and a closed checkout must
 * leave the switch where it was.
 */

"use client";

import { useCallback, useEffect, useState, type ReactNode } from "react";
import { toast } from "sonner";
import { AlertTriangle, Loader2, RefreshCw } from "lucide-react";

import { useAuth } from "@/hooks/use-auth";
import { Switch } from "@/components/ui/switch";
import { Button } from "@/components/ui/button";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

type AutopayStatus = "off" | "pending" | "active" | "halted";

interface AutopayState {
  enabled: boolean;
  status: AutopayStatus;
  available: boolean;
  unavailableReason: string | null;
  planName: string | null;
  planDisplayName: string | null;
  billingCycle: "monthly" | "yearly" | null;
  amountPaise: number | null;
  nextChargeAt: string | null;
  periodEndsAt: string | null;
}

interface AutopaySetup {
  subscriptionId: string;
  keyId: string;
  planName: string;
  billingCycle: "monthly" | "yearly";
  amountPaise: number;
  firstChargeAt: string | null;
}

interface SubscriptionCheckoutResponse {
  razorpay_payment_id: string;
  razorpay_subscription_id: string;
  razorpay_signature: string;
}

type SubscriptionCheckout = new (options: Record<string, unknown>) => {
  open: () => void;
};

const API = "/api/subscription/razorpay/autopay";

function rupees(paise: number | null): string {
  if (paise == null) return "";
  return `₹${(paise / 100).toLocaleString("en-IN")}`;
}

function day(iso: string | null): string {
  return iso ? new Date(iso).toLocaleDateString() : "";
}

/** The Razorpay SDK is a script tag; load it once, on demand. */
function loadCheckout(): Promise<SubscriptionCheckout | null> {
  const existing = (window as unknown as { Razorpay?: SubscriptionCheckout })
    .Razorpay;
  if (existing) return Promise.resolve(existing);
  return new Promise((resolve) => {
    const script = document.createElement("script");
    script.src = "https://checkout.razorpay.com/v1/checkout.js";
    script.async = true;
    script.onload = () =>
      resolve(
        (window as unknown as { Razorpay?: SubscriptionCheckout }).Razorpay ??
          null,
      );
    script.onerror = () => resolve(null);
    document.body.appendChild(script);
  });
}

async function call<T>(path: string, body?: unknown): Promise<T> {
  const res = await fetch(`${API}${path}`, {
    method: body === undefined ? "GET" : "POST",
    headers: { "Content-Type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const message =
      (typeof data?.error === "string" && data.error) ||
      data?.error?.error ||
      data?.message ||
      "Something went wrong. Please try again.";
    throw new Error(message);
  }
  return data as T;
}

export function AutopayCard() {
  const { user } = useAuth();
  const [state, setState] = useState<AutopayState | null>(null);
  const [loadError, setLoadError] = useState(false);
  const [busy, setBusy] = useState(false);
  const [confirmOff, setConfirmOff] = useState(false);

  const load = useCallback(async () => {
    try {
      setLoadError(false);
      setState(await call<AutopayState>(""));
    } catch {
      setLoadError(true);
    }
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  const turnOn = async () => {
    setBusy(true);
    try {
      const setup = await call<AutopaySetup>("/enable", {});
      const Checkout = await loadCheckout();
      if (!Checkout) {
        toast.error("Checkout failed to load. Please refresh and try again.");
        await load();
        return;
      }

      new Checkout({
        key: setup.keyId,
        subscription_id: setup.subscriptionId,
        name: "Converse360",
        description: setup.firstChargeAt
          ? `Autopay: ${rupees(setup.amountPaise)}/${setup.billingCycle === "yearly" ? "year" : "month"} from ${day(setup.firstChargeAt)}`
          : `Autopay: ${rupees(setup.amountPaise)}/${setup.billingCycle === "yearly" ? "year" : "month"}`,
        prefill: {
          name: (user?.user_metadata?.full_name as string) || "",
          email: user?.email || "",
        },
        theme: { color: "#00ac55" },
        handler: (response: SubscriptionCheckoutResponse) => {
          void verify(setup, response);
        },
        modal: {
          // Closed without authorising: the mandate stays pending and the
          // switch stays off.
          ondismiss: () => {
            setBusy(false);
            void load();
          },
        },
      }).open();
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Could not turn on autopay.");
      setBusy(false);
      await load();
    }
  };

  const verify = async (
    setup: AutopaySetup,
    response: SubscriptionCheckoutResponse,
  ) => {
    try {
      const next = await call<AutopayState>("/verify", {
        subscriptionId: response.razorpay_subscription_id,
        paymentId: response.razorpay_payment_id,
        signature: response.razorpay_signature,
      });
      setState(next);
      if (setup.firstChargeAt) {
        toast.success(
          `Autopay is on. First charge on ${day(setup.firstChargeAt)}.`,
        );
      } else {
        toast.success("Autopay is on and your plan is paid.");
        // The plan itself changed; the shell's subscription is read once.
        window.location.reload();
      }
    } catch (err) {
      // Authorised at Razorpay but not confirmed here: the webhook will
      // finish it. Say so instead of inviting a second attempt.
      toast.error(
        (err instanceof Error ? err.message : "") ||
          "Autopay was authorised but we could not confirm it yet. Refresh in a minute.",
      );
      await load();
    } finally {
      setBusy(false);
    }
  };

  const turnOff = async () => {
    setConfirmOff(false);
    setBusy(true);
    try {
      setState(await call<AutopayState>("/disable", {}));
      toast.success("Autopay is off. You will pay manually from now on.");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Could not turn off autopay.");
      await load();
    } finally {
      setBusy(false);
    }
  };

  const onToggle = (checked: boolean) => {
    if (busy || !state) return;
    if (checked) void turnOn();
    else setConfirmOff(true);
  };

  const per = state?.billingCycle === "yearly" ? "year" : "month";

  let description: ReactNode;
  if (!state) {
    description = null;
  } else if (state.status === "active") {
    description = state.nextChargeAt
      ? `Autopay is on. ${rupees(state.amountPaise)} will be charged automatically on ${day(state.nextChargeAt)}, then every ${per}.`
      : `Autopay is on. ${rupees(state.amountPaise)} is charged automatically every ${per}.`;
  } else if (state.status === "pending") {
    description =
      "Autopay setup was started but not authorised. Turn it on again to finish.";
  } else if (state.status === "halted") {
    description = null; // the warning below says it
  } else if (!state.available) {
    description = state.unavailableReason;
  } else {
    description = state.periodEndsAt
      ? `Manual pay. Your current period ends on ${day(state.periodEndsAt)}; pay again from Pricing before then, or turn on autopay.`
      : "Manual pay. You pay each period yourself from Pricing.";
  }

  return (
    <Card>
      <CardHeader>
        <div className="flex items-start justify-between gap-4">
          <div className="space-y-1.5">
            <CardTitle>Autopay</CardTitle>
            <CardDescription>
              Charge the plan automatically each{" "}
              {state?.billingCycle === "yearly" ? "year" : "month"} by card or
              UPI. When off, you pay manually.
            </CardDescription>
          </div>
          {state === null && !loadError ? (
            <Loader2 className="size-5 animate-spin text-muted-foreground" />
          ) : busy ? (
            <Loader2 className="size-5 animate-spin text-muted-foreground" />
          ) : (
            <Switch
              checked={state?.enabled ?? false}
              disabled={!state || (!state.available && !state.enabled)}
              onCheckedChange={onToggle}
              aria-label="Autopay"
            />
          )}
        </div>
      </CardHeader>
      <CardContent className="space-y-3 text-sm">
        {loadError ? (
          <div className="flex items-center gap-2 text-muted-foreground">
            <span>Could not load autopay settings.</span>
            <Button variant="ghost" size="sm" onClick={() => void load()}>
              <RefreshCw className="mr-1 size-3.5" /> Retry
            </Button>
          </div>
        ) : (
          <>
            {state?.status === "halted" && (
              <div className="flex items-start gap-2 rounded-lg border border-amber-500/30 bg-amber-500/10 p-3 text-amber-700 dark:text-amber-400">
                <AlertTriangle className="mt-0.5 size-4 shrink-0" />
                <span>
                  Autopay stopped after repeated failed payments. Pay manually
                  from Pricing, or turn autopay on again with a working card
                  or UPI account.
                </span>
              </div>
            )}
            {description && (
              <p className="text-muted-foreground">{description}</p>
            )}
            <div className="flex gap-6 text-muted-foreground">
              <span>
                Payment mode:{" "}
                <span className="font-medium text-foreground">
                  {state?.enabled ? "Autopay" : "Manual pay"}
                </span>
              </span>
              {state?.planDisplayName && state.amountPaise ? (
                <span>
                  {state.planDisplayName}: {rupees(state.amountPaise)}/{per}
                </span>
              ) : null}
            </div>
          </>
        )}
      </CardContent>

      <Dialog open={confirmOff} onOpenChange={setConfirmOff}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Turn off autopay?</DialogTitle>
            <DialogDescription>
              Nothing more will be charged automatically.
              {state?.periodEndsAt
                ? ` Your plan stays active until ${day(state.periodEndsAt)}; after that you need to pay manually to keep the workspace running.`
                : " You will need to pay manually to keep the workspace running."}
            </DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <Button variant="outline" onClick={() => setConfirmOff(false)}>
              Keep autopay
            </Button>
            <Button variant="destructive" onClick={() => void turnOff()}>
              Turn off
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </Card>
  );
}
