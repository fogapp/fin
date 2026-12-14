import { Link } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { queries } from "@/api/queries";
import { useMarketColumnPrefs } from "@/hooks/useMarketColumnPrefs";
import { workflowTriggerLine } from "@/pages/workflows/draftSteps";
import { Select } from "@/components/ui/select";
import { SkeletonList } from "@/components/ui/skeleton";
import { EmptyState } from "@/components/ui/empty-state";
import { ErrorState } from "@/components/PageState";
import { cn } from "@/lib/utils";
import { formatDate, formatDateTime } from "@/lib/utils";
import { priceSourceLabel } from "@/lib/marketData";
import type { MarketHealth, MarketHealthProblem, WorkflowSummary } from "@/api/types";

/** The seeded scheduled workflows that own market-data syncing. */
const MARKET_SEED_KEYS = ["market_data_sync", "crypto_quotes_sync", "security_news_sync"] as const;

export function MarketSettings() {
  const { data: workflows = [], isLoading, isError, refetch } = useQuery(queries.workflows());
  const { prefs, setPrefs } = useMarketColumnPrefs();

  const syncWorkflows = MARKET_SEED_KEYS
    .map((key) => workflows.find((w) => w.seed_key === key))
    .filter((w): w is WorkflowSummary => !!w);

  return (
    <div className="space-y-8">
      <div className="space-y-4">
        <div>
          <p className="text-sm font-medium">Securities column</p>
          <p className="mt-0.5 text-xs text-muted-foreground">Choose what each row shows in the Market securities list.</p>
        </div>
        <div className="divide-y rounded-xl border">
          <ColumnPrefRow
            label="Primary"
            description="Main bold text"
            value={prefs.primary}
            options={[
              { value: "ticker", label: "Ticker" },
              { value: "name",   label: "Name" },
            ]}
            onChange={(v) => setPrefs({ primary: v as typeof prefs.primary })}
          />
          <ColumnPrefRow
            label="Subtitle"
            description="Small text below primary"
            value={prefs.subtitle}
            options={[
              { value: "name",   label: "Name" },
              { value: "ticker", label: "Ticker" },
              { value: "type",   label: "Type" },
              { value: "none",   label: "None" },
            ]}
            onChange={(v) => setPrefs({ subtitle: v as typeof prefs.subtitle })}
          />
          <ColumnPrefRow
            label="Right top"
            description="Primary value on the right"
            value={prefs.value1}
            options={[
              { value: "price",        label: "Price" },
              { value: "market_value", label: "Market value" },
              { value: "none",         label: "None" },
            ]}
            onChange={(v) => setPrefs({ value1: v as typeof prefs.value1 })}
          />
          <ColumnPrefRow
            label="Right bottom"
            description="Secondary value on the right"
            value={prefs.value2}
            options={[
              { value: "day_change", label: "Day change" },
              { value: "ytd_change", label: "YTD change" },
              { value: "none",       label: "None" },
            ]}
            onChange={(v) => setPrefs({ value2: v as typeof prefs.value2 })}
          />
          <ColumnPrefRow
            label="Sparkline"
            description="Inline 30-day trend line"
            value={prefs.sparkline ? "on" : "off"}
            options={[
              { value: "on",  label: "Show" },
              { value: "off", label: "Hide" },
            ]}
            onChange={(v) => setPrefs({ sparkline: v === "on" })}
          />
        </div>
      </div>

      <PriceFeedHealth />

      <div className="space-y-4">
        <div>
          <p className="text-sm font-medium">Sync schedule</p>
          <p className="mt-0.5 text-xs text-muted-foreground">
            Prices sync on their own: daily closes every hour for whatever is due, and quotes every 15 minutes
            while the market is open. These workflows run the same syncs on a schedule of your choosing — an
            extra run is free when nothing is due.
          </p>
        </div>
        <div className="divide-y rounded-xl border">
          {isLoading && <SkeletonList rows={3} rowClassName="h-10 rounded-lg" className="p-4" />}
          {isError && <ErrorState title="Failed to load workflows" onRetry={() => refetch()} />}
          {syncWorkflows.map((w) => (
            <SyncWorkflowRow key={w.id} workflow={w} />
          ))}
          {!isLoading && !isError && syncWorkflows.length === 0 && (
            <EmptyState
              title="No market sync workflows found."
              description="They are seeded automatically for each household."
              className="py-6"
            />
          )}
        </div>
      </div>
    </div>
  );
}

/** How current the tracked instruments are, what a provider can't price and
 *  why, and how much of each provider's request allowance is spent. */
function PriceFeedHealth() {
  const { data, isLoading, isError, refetch } = useQuery(queries.marketHealth());

  return (
    <div className="space-y-4">
      <div>
        <p className="text-sm font-medium">Price feed</p>
        <p className="mt-0.5 text-xs text-muted-foreground">
          Freshness of the instruments you hold, watch or benchmark against.
          {data?.last_synced_at ? ` Last sync ${formatDateTime(data.last_synced_at)}.` : ""}
        </p>
      </div>
      {isLoading && <SkeletonList rows={2} rowClassName="h-10 rounded-lg" />}
      {isError && <ErrorState title="Failed to load price feed health" onRetry={() => refetch()} />}
      {data && (
        <>
          <dl className="grid grid-cols-2 gap-px overflow-hidden rounded-xl border bg-border sm:grid-cols-4">
            <HealthStat label="Up to date" value={data.instruments.up_to_date} of={data.instruments.priced} />
            <HealthStat label="Waiting to sync" value={data.instruments.due} />
            <HealthStat label="Failing" value={data.instruments.failing} tone={data.instruments.failing > 0 ? "warning" : undefined} />
            <HealthStat label="Not priced" value={data.instruments.disabled} />
          </dl>
          <ProviderUsage providers={data.providers} />
          {data.problems.length > 0 && (
            <div className="divide-y rounded-xl border">
              {data.problems.map((problem) => <ProblemRow key={problem.id} problem={problem} />)}
            </div>
          )}
        </>
      )}
    </div>
  );
}

function HealthStat({ label, value, of, tone }: { label: string; value: number; of?: number; tone?: "warning" }) {
  return (
    <div className="bg-card px-4 py-3">
      <dt className="text-xs text-muted-foreground">{label}</dt>
      <dd className={cn("mt-0.5 text-sm font-semibold tabular-nums", tone === "warning" && "text-warning")}>
        {value}
        {of != null && <span className="font-normal text-muted-foreground"> / {of}</span>}
      </dd>
    </div>
  );
}

function ProviderUsage({ providers }: { providers: MarketHealth["providers"] }) {
  const shown = providers.filter((p) => p.configured && (p.windows.length > 0 || p.blocked_until));
  if (shown.length === 0) return null;

  return (
    <div className="divide-y rounded-xl border">
      {shown.map((p) => (
        <div key={p.provider} className="flex flex-wrap items-center justify-between gap-x-4 gap-y-1 px-4 py-3">
          <p className="text-sm font-medium">{priceSourceLabel(p.provider)}</p>
          <p className="text-xs tabular-nums text-muted-foreground">
            {p.windows.map((w) => `${w.used} of ${w.limit} requests this ${w.window}`).join(" · ")}
            {p.blocked_until && (
              <span className="text-warning">
                {p.windows.length > 0 ? " · " : ""}rate limited until {formatDateTime(p.blocked_until)}
              </span>
            )}
          </p>
        </div>
      ))}
    </div>
  );
}

function ProblemRow({ problem: p }: { problem: MarketHealthProblem }) {
  return (
    <div className="flex items-start justify-between gap-4 px-4 py-3">
      <div className="min-w-0">
        <p className="flex items-center gap-2 text-sm font-medium">
          <span
            className={cn("h-1.5 w-1.5 shrink-0 rounded-full", p.disabled ? "bg-muted-foreground/40" : "bg-warning")}
          />
          <Link
            to={`/market#id=${encodeURIComponent(p.param)}`}
            className="truncate rounded hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
          >
            {p.name}
          </Link>
        </p>
        <p className="mt-0.5 text-xs text-muted-foreground">
          {p.disabled
            ? `${priceSourceLabel(p.provider)} doesn't price this — no longer asked. Refresh it from its page to try again.`
            : `${priceSourceLabel(p.provider)} failed ${p.consecutive_failures} time${p.consecutive_failures === 1 ? "" : "s"} running; retrying.`}
        </p>
        {p.last_error && <p className="mt-0.5 break-words text-tiny text-muted-foreground">{p.last_error}</p>}
      </div>
      <p className="shrink-0 text-right text-xs tabular-nums text-muted-foreground">
        {p.latest_price_date ? `Last price ${formatDate(p.latest_price_date)}` : "No prices"}
      </p>
    </div>
  );
}

function SyncWorkflowRow({ workflow: w }: { workflow: WorkflowSummary }) {
  return (
    <div className="flex items-center justify-between gap-4 px-4 py-3">
      <div className="min-w-0">
        <p className="flex items-center gap-2 text-sm font-medium">
          <span
            title={w.active ? "Active" : "Inactive"}
            className={cn("h-1.5 w-1.5 shrink-0 rounded-full", w.active ? "bg-positive" : "bg-muted-foreground/40")}
          />
          <span className="truncate">{w.name}</span>
        </p>
        <p className="mt-0.5 truncate text-xs text-muted-foreground">{workflowTriggerLine(w)}</p>
      </div>
      <Link
        to={`/workflows/${w.id}`}
        className="shrink-0 rounded text-xs text-muted-foreground transition-colors hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
      >
        Edit schedule
      </Link>
    </div>
  );
}

function ColumnPrefRow({ label, description, value, options, onChange }: {
  label: string;
  description: string;
  value: string;
  options: { value: string; label: string }[];
  onChange: (v: string) => void;
}) {
  return (
    <div className="flex items-center justify-between px-4 py-3">
      <div>
        <p className="text-sm font-medium">{label}</p>
        <p className="text-xs text-muted-foreground">{description}</p>
      </div>
      <Select
        value={value}
        onChange={(e) => onChange(e.target.value)}
        aria-label={label}
        wrapperClassName="w-36 shrink-0"
        className="h-8 pl-2"
      >
        {options.map((o) => (
          <option key={o.value} value={o.value}>{o.label}</option>
        ))}
      </Select>
    </div>
  );
}
