"use client";

import { useState } from "react";
import { RefreshCw, WifiOff } from "lucide-react";

import { Button } from "@/components/ui/button";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { useAuth } from "@/hooks/use-auth";

/**
 * Shown when the workspace list could not be LOADED (network drop, API 5xx).
 *
 * ⚠️ Distinct from `NoWorkspace`, which is the real "member of nothing" state.
 * Both used to render the same screen because a failed request left the list
 * empty — so a temporary API blip told a paying member they had been removed.
 */
export function ConnectionError() {
  const { retryWorkspaces } = useAuth();
  const [retrying, setRetrying] = useState(false);

  return (
    <div className="flex h-dvh items-center justify-center bg-background p-4">
      <Card className="w-full max-w-md border-border bg-card">
        <CardHeader className="items-center text-center">
          <div className="mb-2 flex size-11 items-center justify-center rounded-full bg-muted">
            <WifiOff className="size-5 text-muted-foreground" />
          </div>
          <CardTitle>Couldn&apos;t connect</CardTitle>
          <CardDescription>
            We couldn&apos;t load your workspaces. This is usually temporary —
            your account and data are unaffected.
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Button
            className="w-full"
            disabled={retrying}
            onClick={async () => {
              setRetrying(true);
              try {
                await retryWorkspaces();
              } finally {
                setRetrying(false);
              }
            }}
          >
            <RefreshCw className={`size-4 ${retrying ? "animate-spin" : ""}`} />
            {retrying ? "Retrying…" : "Retry"}
          </Button>
        </CardContent>
      </Card>
    </div>
  );
}
