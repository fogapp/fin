import { useState } from "react";
import { X, Plus } from "lucide-react";
import { ChipInput, type ComboboxOption } from "@/fog-ui/fog/combobox";
import type { BenchmarkMeta } from "@/api/types";
import { Hint } from "@/fog-ui/fog/hint";

interface Props {
  selected: string[];
  onAdd: (symbol: string) => void;
  onRemove: (symbol: string) => void;
  suggestions: BenchmarkMeta[];
  colors: Record<string, string>;
}

/**
 * The benchmarks a chart compares against: each a chip in its line's colour,
 * then a "Compare…" field whose matches are the suggestions not yet chosen,
 * or any other ticker as typed. fog-ui's ChipInput is the field; the chips
 * are drawn here so each can wear its series colour.
 */
export function BenchmarkCombobox({ selected, onAdd, onRemove, suggestions, colors }: Props) {
  const [query, setQuery] = useState("");
  const normalised = query.trim().toUpperCase();

  const options: ComboboxOption[] = suggestions
    .filter(
      (s) =>
        !selected.includes(s.symbol) &&
        (s.symbol.includes(normalised) || s.label.toUpperCase().includes(normalised)),
    )
    .map((s) => ({ value: s.symbol, label: s.symbol, hint: s.label }));

  const canAddCustom =
    normalised.length > 0 &&
    normalised.length <= 10 &&
    !selected.includes(normalised) &&
    !suggestions.some((s) => s.symbol === normalised);

  return (
    <div className="flex flex-wrap items-center gap-1">
      {selected.map((symbol) => (
        <span
          key={symbol}
          style={{ borderColor: colors[symbol], color: colors[symbol] }}
          className="flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs font-medium"
        >
          {symbol}
          <Hint text={`Remove ${symbol}`}>
            <button
              onClick={() => onRemove(symbol)}
              className="rounded-full opacity-60 hover:opacity-100 focus-visible:opacity-100 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
              aria-label={`Remove ${symbol}`}
            >
              <X size={10} />
            </button>
          </Hint>
        </span>
      ))}

      <div className="relative">
        <Plus size={10} className="pointer-events-none absolute top-1/2 left-2.5 z-10 -translate-y-1/2 text-muted-foreground" />
        <ChipInput
          aria-label="Add benchmark to compare"
          placeholder="Compare…"
          // The chosen are the chips above; the field only adds.
          values={[]}
          onChange={([symbol]) => { if (symbol) onAdd(symbol.toUpperCase()); }}
          options={options}
          onQueryChange={setQuery}
          create={canAddCustom ? { label: (typed) => <><span className="font-mono font-semibold">{typed.toUpperCase()}</span><span className="text-muted-foreground">add ticker</span></>, onCreate: (typed) => onAdd(typed.trim().toUpperCase()) } : undefined}
          renderOption={(o) => (
            <>
              <span className="font-mono font-semibold">{o.label}</span>
              <span className="text-muted-foreground">{o.hint}</span>
            </>
          )}
          className="h-auto min-h-0 w-28 rounded-full py-0.5 pr-2.5 pl-6 text-xs shadow-none hover:border-foreground/40"
          contentClassName="w-auto min-w-40 text-xs"
        />
      </div>
    </div>
  );
}
