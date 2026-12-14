import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { queries } from "@/api/queries";
import { PageHeader } from "@/components/layout/PageHeader";
import { ErrorState } from "@/components/PageState";
import { StatRibbon, type StatItem } from "@/components/StatRibbon";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Skeleton } from "@/components/ui/skeleton";
import { ChartCard, FanChart, SegmentedToggle } from "@/components/charts";
import { formatCurrency, formatDate } from "@/lib/utils";
import type { RetirementProjection } from "@/api/types";
import { AssumptionsForm } from "./AssumptionsForm";

// ── Retirement / FIRE ─────────────────────────────────────────────────────────
// Headline figures, a fan of simulated outcomes around the straight-line
// projection with the FIRE number drawn across it, and every assumption
// editable beside the chart. All money is in today's dollars (real returns),
// so the FIRE number never needs inflating in the reader's head.

/** Shorter looks at the chart, offered when the projection runs past them. */
const HORIZONS = [5, 10, 20, 30];

/** Unsigned share, for "x% of the way there" (formatPercent signs changes). */
const share = (v: number) => `${Math.round(v)}%`;

export function RetirementSection() {
  const { data, isLoading, isError, refetch } = useQuery(queries.retirement());
  // "" = the whole projection (to the target age). A choice the projection no
  // longer reaches — the target age moved closer — falls back to the whole.
  const [horizon, setHorizon] = useState("");

  if (isLoading) return <RetirementLoading />;
  if (isError || !data) return <ErrorState title="Failed to load the retirement projection" onRetry={() => refetch()} />;

  const { results, inputs, assumptions } = data;
  const subtitleAge = inputs.current_age != null ? ` · target age ${assumptions.target_retirement_age}` : "";
  const shorter = HORIZONS.filter((years) => years < results.horizon_years);
  const years = shorter.find((y) => String(y) === horizon);
  // The series opens on today, so N years is N + 1 points.
  const series = years != null ? data.series.slice(0, years + 1) : data.series;

  return (
    <div className="flex flex-col">
      <PageHeader title="Retirement" subtitle={`In today's dollars${subtitleAge}`} />
      <StatRibbon borderTop={false} stats={headline(data)} />

      <div className="grid items-start gap-6 p-6 xl:grid-cols-[minmax(0,1fr)_340px]">
        <div className="min-w-0 space-y-6">
          <ChartCard
            title="Projection"
            subtitle={`${results.paths.toLocaleString("en-US")} simulated paths at ${assumptions.expected_real_return}% ± ${assumptions.return_volatility}% real a year`}
            control={shorter.length > 0 ? (
              <SegmentedToggle
                label="Projection horizon"
                options={[
                  ...shorter.map((y) => ({ value: String(y), label: `${y}Y` })),
                  { value: "", label: `${results.horizon_years}Y` },
                ]}
                value={years != null ? String(years) : ""}
                onChange={setHorizon}
              />
            ) : undefined}
          >
            <FanChart
              data={series}
              xKey="year"
              low="p10"
              mid="p50"
              high="p90"
              line="deterministic"
              labels={{ band: "10th–90th percentile", mid: "Median", line: "Straight-line" }}
              target={results.fire_number}
              targetLabel={results.fire_number != null ? `FIRE number ${formatCurrency(results.fire_number, true)}` : undefined}
              labelFormat={(year) => {
                const age = data.series.find((p) => String(p.year) === year)?.age;
                return age != null ? `${year} · age ${age}` : year;
              }}
            />
          </ChartCard>
          <StartingPoint data={data} />
        </div>

        <Card>
          <CardHeader className="pb-3">
            <CardTitle>Assumptions</CardTitle>
          </CardHeader>
          <CardContent>
            <AssumptionsForm data={data} />
          </CardContent>
        </Card>
      </div>
    </div>
  );
}

function headline({ results, assumptions, inputs }: RetirementProjection): StatItem[] {
  const fiValue =
    results.fire_number == null ? "—"
    : results.years_to_fi === 0 ? "Reached"
    : results.fi_year == null ? "Not within 100 years"
    : results.fi_age != null ? `${results.fi_year} (age ${results.fi_age})`
    : String(results.fi_year);

  const stats: StatItem[] = [
    { label: "FIRE number", value: formatCurrency(results.fire_number, true) },
    {
      label: "Progress",
      value: results.progress_percent != null ? share(results.progress_percent) : "—",
      highlight: results.progress_percent != null && results.progress_percent >= 100 ? "positive" : undefined,
    },
    { label: "FI year", value: fiValue },
    {
      label: "Coast FIRE",
      value: results.coast_fire_number == null
        ? "Add an age"
        : `${formatCurrency(results.coast_fire_number, true)}${results.coast_fire_reached ? " · reached" : ""}`,
      highlight: results.coast_fire_reached ? "positive" : undefined,
    },
    {
      label: inputs.current_age != null ? `Chance by age ${assumptions.target_retirement_age}` : `Chance by ${results.probability_year}`,
      value: results.success_probability != null ? share(results.success_probability) : "—",
    },
  ];
  return stats;
}

/** Where the numbers come from — every input visible, per the FIRE framing rules. */
function StartingPoint({ data }: { data: RetirementProjection }) {
  const { inputs, assumptions, defaults, results } = data;
  const source = (s: string) => (s === "trailing" ? "last 12 months" : "your plan");
  return (
    <div className="space-y-1 text-xs text-muted-foreground">
      <p>
        Starting from <span className="font-medium text-foreground">{formatCurrency(inputs.starting_balance)}</span>
        {assumptions.include_home_equity
          ? <> — your net worth, home equity included.</>
          : <> — net worth of {formatCurrency(inputs.net_worth)} less {formatCurrency(inputs.home_equity)} of home equity.</>}
      </p>
      <p>
        Spending {formatCurrency(inputs.annual_spending)} a year ({source(inputs.annual_spending_source)}), adding{" "}
        {formatCurrency(inputs.annual_contribution)} a year ({source(inputs.annual_contribution_source)}). The
        last-12-months figures cover {formatDate(defaults.from)} to {formatDate(defaults.to)}, transfers excluded.
      </p>
      <p>
        The chance is the share of paths at or above the FIRE number in {results.probability_year}. Returns are drawn
        independently each year, which ignores the way real markets revert after a crash — read the outer bands as a
        model's opinion, not history's. Not financial advice.
      </p>
    </div>
  );
}

function RetirementLoading() {
  return (
    <div className="space-y-6 p-6">
      <Skeleton className="h-6 w-32" />
      <Skeleton className="h-10 rounded-xl" />
      <div className="grid gap-6 xl:grid-cols-[1fr_340px]">
        <Skeleton className="h-80 rounded-xl" />
        <Skeleton className="h-96 rounded-xl" />
      </div>
    </div>
  );
}
