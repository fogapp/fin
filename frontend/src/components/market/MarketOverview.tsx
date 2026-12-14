/**
 * The Market page's home pane, in two columns. The main column is the
 * household's universe at a glance: the benchmark indices, then every
 * holding and every watched security as a quote table. The right rail is
 * the day's pulse: the portfolio, the biggest movers among tracked
 * instruments, and an aggregated news feed. The columns stack when the
 * pane is narrow — a container query, since the pane's width depends on
 * the list column and the app sidebar rather than the window.
 */
import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { ArrowUpRight, ArrowDownRight, Newspaper } from "lucide-react";
import { queries } from "@/api/queries";
import { PageHeader } from "@/components/layout/PageHeader";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";
import { EmptyState } from "@/components/ui/empty-state";
import { Skeleton } from "@/components/ui/skeleton";
import { ErrorState } from "@/components/PageState";
import { ChartLabel } from "@/components/charts";
import { TrendSparkline } from "./TrendSparkline";
import { ChangePct } from "./ChangePct";
import { SecurityTable } from "./SecurityTable";
import { cn, formatCurrency, formatDate, moneyColor } from "@/lib/utils";
import type { MoverStat, MarketNewsItem, SecuritySummary } from "@/api/types";

interface Props {
  onSelect: (param: string) => void;
}

/** Articles shown before "Show all". */
const NEWS_PREVIEW = 6;

export function MarketOverview({ onSelect }: Props) {
  const { data: summary, isLoading, isError, refetch } = useQuery(queries.marketSummary());
  const { data: securities = [] } = useQuery(queries.securities());
  const { data: portfolio } = useQuery(queries.portfolio());
  const { data: performance } = useQuery(queries.portfolioPerformance());

  if (isLoading) return <OverviewSkeleton />;
  if (isError || !summary) {
    return (
      <div className="flex flex-col">
        <PageHeader title="Market" level={1} />
        <ErrorState title="Failed to load market overview" onRetry={() => refetch()} />
      </div>
    );
  }

  const indices = (summary.indices ?? []).filter((i) => i.close != null);
  const gainers = summary.movers?.gainers ?? [];
  const losers = summary.movers?.losers ?? [];

  const holdings = securities.filter((s) => s.market_value > 0).sort((a, b) => b.market_value - a.market_value);
  const holdingsTotal = holdings.reduce((sum, s) => sum + s.market_value, 0);
  const watchlist = securities.filter((s) => s.watched);

  return (
    <div className="flex flex-col">
      <PageHeader title="Market" level={1} subtitle={summary.as_of ? `as of ${formatDate(summary.as_of)}` : undefined} />

      <div className="@container p-6">
        <div className="grid gap-6 @4xl:grid-cols-[minmax(0,1fr)_20rem] @6xl:grid-cols-[minmax(0,1fr)_22rem]">
          {/* Main column: indices, holdings, watchlist */}
          <div className="min-w-0 space-y-6">
            {indices.length > 0 && (
              <section aria-label="Indices">
                <ChartLabel>Indices</ChartLabel>
                <div className="@container">
                  <div className="grid grid-cols-2 gap-3 @2xl:grid-cols-4">
                    {indices.map((index) => (
                      <Card key={index.symbol}>
                        <CardContent className="flex items-center justify-between gap-2 p-3">
                          <div className="min-w-0">
                            {/* The level shown is the tracking ETF's share price, not the
                                index's own — name the ETF so the number isn't read as one. */}
                            <p className="truncate text-xs font-medium text-muted-foreground" title={`${index.symbol}, the ETF tracking the ${index.label}`}>
                              {index.label} <span className="font-normal">· {index.symbol}</span>
                            </p>
                            <p className="text-sm font-semibold tabular-nums">{formatCurrency(index.close!)}</p>
                            <ChangePct value={index.day_change_pct} className="text-xs font-medium" />
                          </div>
                          <TrendSparkline data={index.spark} className="shrink-0" />
                        </CardContent>
                      </Card>
                    ))}
                  </div>
                </div>
              </section>
            )}

            {holdings.length > 0 && (
              <section aria-label="Your holdings">
                <SectionHeading title="Your holdings" securities={holdings} />
                <Card>
                  <CardContent className="p-0">
                    <SecurityTable securities={holdings} holdingsTotal={holdingsTotal} onSelect={onSelect} aria-label="Your holdings" />
                  </CardContent>
                </Card>
              </section>
            )}

            <section aria-label="Watchlist">
              <SectionHeading title="Watchlist" securities={watchlist} />
              {watchlist.length === 0 ? (
                <Card>
                  <CardContent className="p-4 text-xs text-muted-foreground">
                    Nothing watched yet. Add a ticker with + to follow it here.
                  </CardContent>
                </Card>
              ) : (
                <Card>
                  <CardContent className="p-0">
                    <SecurityTable securities={watchlist} onSelect={onSelect} aria-label="Watchlist" />
                  </CardContent>
                </Card>
              )}
            </section>
          </div>

          {/* Right rail: portfolio, movers, news */}
          <aside className="min-w-0 space-y-6" aria-label="Today">
            {portfolio?.summary && portfolio.summary.total_value > 0 && (
              <PortfolioCard
                totalValue={portfolio.summary.total_value}
                unrealizedGl={portfolio.summary.unrealized_gl}
                history={portfolio.portfolio_history
                  ? Object.entries(portfolio.portfolio_history).sort(([a], [b]) => a.localeCompare(b)).map(([, v]) => v)
                  : []}
                holdings={holdings}
                twrPct={performance?.twr_pct ?? null}
                xirrPct={performance?.xirr_pct ?? null}
              />
            )}
            <MoversList title="Top Gainers" icon={ArrowUpRight} movers={gainers} onSelect={onSelect} />
            <MoversList title="Top Losers" icon={ArrowDownRight} movers={losers} onSelect={onSelect} />
            <NewsFeed news={summary.news ?? []} onSelect={onSelect} />
          </aside>
        </div>
      </div>
    </div>
  );
}

/** Section label with the day's breadth: how many rows are up and down. */
function SectionHeading({ title, securities }: { title: string; securities: SecuritySummary[] }) {
  const up = securities.filter((s) => (s.day_change_pct ?? 0) > 0).length;
  const down = securities.filter((s) => (s.day_change_pct ?? 0) < 0).length;
  return (
    <div className="mb-2 flex items-baseline justify-between gap-2">
      <p className="text-xs font-medium text-muted-foreground">{title}</p>
      {up + down > 0 && (
        <p className="text-caption tabular-nums text-muted-foreground">
          <span className="text-positive">{up} up</span> · <span className="text-negative">{down} down</span>
        </p>
      )}
    </div>
  );
}

function PortfolioCard({ totalValue, unrealizedGl, history, holdings, twrPct, xirrPct }: {
  totalValue: number;
  unrealizedGl: number;
  history: number[];
  holdings: SecuritySummary[];
  twrPct: number | null;
  xirrPct: number | null;
}) {
  // Today's move, estimated from each priced holding's day change: a value V
  // after a p% day was V / (1 + p/100) the session before.
  const priced = holdings.filter((s) => s.day_change_pct != null);
  const dayChange = priced.reduce((sum, s) => sum + s.market_value * s.day_change_pct! / (100 + s.day_change_pct!), 0);
  const pricedValue = priced.reduce((sum, s) => sum + s.market_value, 0);
  const dayChangePct = pricedValue - dayChange > 0 ? (dayChange / (pricedValue - dayChange)) * 100 : null;

  return (
    <section aria-label="Your portfolio">
      <ChartLabel>Your Portfolio</ChartLabel>
      <Card>
        <CardContent className="space-y-3 p-4">
          <div className="flex items-end justify-between gap-3">
            <div>
              <p className="text-xs text-muted-foreground">Total value</p>
              <p className="text-xl font-bold tabular-nums tracking-tight">{formatCurrency(totalValue, true)}</p>
            </div>
            {history.length > 1 && <TrendSparkline data={history} width={120} height={32} />}
          </div>
          <div className="grid grid-cols-2 gap-x-4 gap-y-3">
            {priced.length > 0 && (
              <div title="Estimated from today's change in each priced holding.">
                <p className="text-xs text-muted-foreground">Today</p>
                <p className={cn("text-sm font-semibold tabular-nums", moneyColor(dayChange))}>
                  {dayChange >= 0 ? "+" : ""}{formatCurrency(dayChange, true)}
                  {dayChangePct != null && <ChangePct value={dayChangePct} className="ml-1.5 text-xs font-medium" />}
                </p>
              </div>
            )}
            <div>
              <p className="text-xs text-muted-foreground">Unrealized G/L</p>
              <p className={cn("text-sm font-semibold tabular-nums", moneyColor(unrealizedGl))}>
                {unrealizedGl >= 0 ? "+" : ""}{formatCurrency(unrealizedGl, true)}
              </p>
            </div>
            {twrPct != null && (
              <div title="Time-weighted return: performance of the picks themselves, comparable to a benchmark.">
                <p className="text-xs text-muted-foreground">TWR (1Y)</p>
                <p className="text-sm font-semibold"><ChangePct value={twrPct} /></p>
              </div>
            )}
            {xirrPct != null && (
              <div title="Money-weighted return (XIRR): what your invested dollars actually earned, including timing.">
                <p className="text-xs text-muted-foreground">XIRR (1Y)</p>
                <p className="text-sm font-semibold"><ChangePct value={xirrPct} /></p>
              </div>
            )}
          </div>
        </CardContent>
      </Card>
    </section>
  );
}

function NewsFeed({ news, onSelect }: { news: MarketNewsItem[]; onSelect: (param: string) => void }) {
  const [showAll, setShowAll] = useState(false);
  const shown = showAll ? news : news.slice(0, NEWS_PREVIEW);

  return (
    <section aria-label="News">
      <ChartLabel>News</ChartLabel>
      {news.length === 0 ? (
        <EmptyState
          icon={Newspaper}
          title="No news yet"
          description="News syncs for tracked equities as providers publish it."
          className="py-10"
        />
      ) : (
        <>
          <div className="divide-y">
            {shown.map((article) => (
              <NewsRow key={article.url} article={article} onSelect={onSelect} />
            ))}
          </div>
          {news.length > NEWS_PREVIEW && (
            <Button variant="ghost" size="xs" className="mt-1 text-muted-foreground" onClick={() => setShowAll((v) => !v)}>
              {showAll ? "Show fewer" : `Show all ${news.length}`}
            </Button>
          )}
        </>
      )}
    </section>
  );
}

function MoversList({ title, icon: Icon, movers, onSelect }: {
  title: string;
  icon: React.ComponentType<{ size?: number | string; className?: string }>;
  movers: MoverStat[];
  onSelect: (param: string) => void;
}) {
  return (
    <div>
      <ChartLabel>{title}</ChartLabel>
      {movers.length === 0 ? (
        <p className="py-4 text-xs text-muted-foreground">Nothing moving today.</p>
      ) : (
        <Card>
          <CardContent className="divide-y p-0">
            {movers.map((mover) => (
              <button
                key={mover.id}
                onClick={() => onSelect(mover.param)}
                className="flex w-full items-center gap-3 px-4 py-2.5 text-left text-sm transition-colors hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-primary"
              >
                <Icon size={14} className={cn("shrink-0", moneyColor(mover.day_change_pct))} />
                <div className="min-w-0 flex-1">
                  <p className="font-medium leading-tight">{mover.ticker ?? mover.display_name}</p>
                  <p className="truncate text-caption leading-tight text-muted-foreground">{mover.name}</p>
                </div>
                <TrendSparkline data={mover.spark} className="shrink-0" />
                <div className="w-20 text-right">
                  {mover.close != null && <p className="text-xs tabular-nums leading-tight">{formatCurrency(mover.close)}</p>}
                  <ChangePct value={mover.day_change_pct} className="text-xs font-medium" />
                </div>
              </button>
            ))}
          </CardContent>
        </Card>
      )}
    </div>
  );
}

function NewsRow({ article, onSelect }: { article: MarketNewsItem; onSelect: (param: string) => void }) {
  const sentimentColor = article.sentiment?.toLowerCase().includes("bullish")
    ? "text-positive"
    : article.sentiment?.toLowerCase().includes("bearish")
      ? "text-negative"
      : "text-muted-foreground";

  return (
    <div className="py-2.5">
      <div className="flex items-start gap-2">
        {article.ticker && article.param && (
          <button
            onClick={() => onSelect(article.param!)}
            className="mt-px shrink-0 rounded-full bg-muted px-1.5 py-px text-tiny font-semibold text-muted-foreground transition-colors hover:bg-accent hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
          >
            {article.ticker}
          </button>
        )}
        <a
          href={article.url}
          target="_blank"
          rel="noopener noreferrer"
          className="min-w-0 text-sm font-medium leading-snug hover:underline"
        >
          {article.title}
        </a>
      </div>
      {article.summary && <p className="mt-0.5 line-clamp-2 text-xs text-muted-foreground">{article.summary}</p>}
      <div className="mt-1 flex items-center gap-2 text-xs text-muted-foreground">
        <span>{article.source}</span>
        {article.published_at && <span>· {formatNewsDate(article.published_at)}</span>}
        {article.sentiment && (
          <span className={cn("font-medium capitalize", sentimentColor)}>
            · {article.sentiment.replace(/_/g, " ").toLowerCase()}
          </span>
        )}
      </div>
    </div>
  );
}

/** AlphaVantage timestamps arrive as YYYYMMDDTHHMMSS. */
function formatNewsDate(raw: string): string {
  const iso = raw.replace(/(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})/, "$1-$2-$3T$4:$5:$6");
  const date = new Date(iso);
  return Number.isNaN(date.getTime())
    ? raw
    : date.toLocaleDateString("en-US", { month: "short", day: "numeric", year: "numeric" });
}

function OverviewSkeleton() {
  return (
    <div className="flex flex-col">
      <div className="flex h-14 items-center border-b px-6"><Skeleton className="h-5 w-24" /></div>
      <div className="@container p-6">
        <div className="grid gap-6 @4xl:grid-cols-[minmax(0,1fr)_20rem] @6xl:grid-cols-[minmax(0,1fr)_22rem]">
          <div className="space-y-6">
            <div className="@container">
              <div className="grid grid-cols-2 gap-3 @2xl:grid-cols-4">
                {Array.from({ length: 4 }).map((_, i) => <Skeleton key={i} className="h-16 rounded-xl" />)}
              </div>
            </div>
            <Skeleton className="h-64 rounded-xl" />
            <Skeleton className="h-48 rounded-xl" />
          </div>
          <div className="space-y-6">
            <Skeleton className="h-36 rounded-xl" />
            <Skeleton className="h-48 rounded-xl" />
            <Skeleton className="h-48 rounded-xl" />
          </div>
        </div>
      </div>
    </div>
  );
}
