import type { Deal, PipelineStage } from "@/types";

/**
 * Terminal stages are recognised by NAME ("Won" / "Lost", case-insensitive).
 * `pipeline_stages` has no kind column, and the seeded pipelines name them so.
 */
export type StageKind = "won" | "lost" | "open";

export function stageKind(stage: Pick<PipelineStage, "name">): StageKind {
  const n = stage.name.trim().toLowerCase();
  if (n === "won" || n === "closed won") return "won";
  if (n === "lost" || n === "closed lost") return "lost";
  return "open";
}

/** The stage a deal with this terminal status belongs in, if the pipeline has one. */
export function terminalStageFor(
  status: "won" | "lost",
  stages: PipelineStage[],
): PipelineStage | null {
  const sorted = [...stages].sort((a, b) => a.position - b.position);
  const named = sorted.find((s) => stageKind(s) === status);
  if (named) return named;
  // Legacy pipelines: no "Lost" stage exists, but the last stage has always
  // been the won stage.
  return status === "won" ? (sorted[sorted.length - 1] ?? null) : null;
}

/**
 * The column a deal should DISPLAY in. Status is authoritative for terminal
 * deals: rows marked won/lost before stages followed status still carry their
 * old `stage_id` (typically Negotiation), and must not render there.
 */
export function displayStageId(deal: Deal, stages: PipelineStage[]): string {
  if (deal.status === "won" || deal.status === "lost") {
    const target = terminalStageFor(deal.status, stages);
    if (target) return target.id;
  }
  return deal.stage_id;
}
