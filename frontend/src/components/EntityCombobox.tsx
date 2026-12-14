import { useState, type ReactNode } from "react";
import { useMutation, useQueryClient, type QueryKey } from "@tanstack/react-query";
import { Check } from "lucide-react";
import { cn } from "@/lib/utils";
import { FieldError } from "@/components/ui/field";
import { Autocomplete, type ComboboxOption } from "@/fog-ui/fog/combobox";
import { invalidate } from "@/api/keys";

// ── Entity combobox ───────────────────────────────────────────────────────────
// The one search-or-create picker behind AccountCombobox, MerchantCombobox,
// CategoryCombobox and the time zone card. fog-ui's Autocomplete does the
// interaction (a field with the matches under it: arrows walk the list, Enter
// chooses, Escape closes the list and only the list, so a dialog or drawer
// around it stays); this keeps fin's props: per-entity filtering, row
// rendering, an optional pinned clear row, and a Create row that posts.

/** The create endpoints return the bare record, not the list row (no counts),
 *  so only the id and canonical name are read back from it. */
export interface CreatedEntity {
  id: string;
  name: string;
}

export interface EntityComboboxCreate {
  mutationFn: (name: string) => Promise<CreatedEntity>;
  /** Query cache to refresh so the created item shows up in future lists. */
  invalidateKey: QueryKey;
  /** Create-row label for the typed name, e.g. Create “Coffee”. */
  label: (name: string) => ReactNode;
}

interface Props<T> {
  value: string;
  onChange: (id: string) => void;
  items: T[];
  getId: (item: T) => string;
  /** Display text written into the input when the item is selected. */
  getLabel: (item: T) => string;
  /** Name compared against the query to suppress the Create row (label by default). */
  getMatchName?: (item: T) => string;
  /** Called with the trimmed, lower-cased query. */
  filter: (item: T, query: string) => boolean;
  /** Row content rendered after the check icon. */
  renderOption: (item: T) => ReactNode;
  /**
   * Overrides the selected-item lookup, letting a wrapper resolve `value`
   * against a wider list than the one shown (e.g. hidden/excluded accounts).
   */
  selectedItem?: T | null;
  /** For a `<label htmlFor>`. */
  id?: string;
  ariaLabel: string;
  placeholder: string;
  className?: string;
  inputClassName?: string;
  autoFocus?: boolean;
  /** Called when focus leaves the field. */
  onClose?: () => void;
  create?: EntityComboboxCreate;
  /** Adds a clear-selection row pinned to the top until something is typed (CategoryCombobox's "No category"). */
  sentinelLabel?: ReactNode;
  /** Shown when nothing matches and no Create row applies. */
  emptyMessage?: string;
}

// The pinned clear row's value; never an entity id.
const NONE = "\u0000none";

const FIELD =
  "h-9 rounded-lg border-input bg-background shadow-sm transition-colors focus-visible:border-input focus-visible:ring-2 focus-visible:ring-primary";
// A caller's inputClassName replaces the field's look (e.g. the drawer's inline
// editors, which read as text): take off the box first.
const BARE = "h-auto rounded-none border-0 px-0 py-0 shadow-none focus-visible:ring-0";

export function EntityCombobox<T>({
  value,
  onChange,
  items,
  getId,
  getLabel,
  getMatchName = getLabel,
  filter,
  renderOption,
  selectedItem,
  id,
  ariaLabel,
  placeholder,
  className,
  inputClassName,
  autoFocus,
  onClose,
  create: createConfig,
  sentinelLabel,
  emptyMessage,
}: Props<T>) {
  const qc = useQueryClient();
  const selected = selectedItem !== undefined ? selectedItem : items.find((it) => getId(it) === value) ?? null;
  const selectedLabel = selected ? getLabel(selected) : "";
  // The field's text is held here, not in the Autocomplete, so it can follow
  // the chosen one's name when the list arrives after the value (a prefill).
  const [text, setText] = useState(selectedLabel);
  const [error, setError] = useState("");

  // Adjust-state-during-render: the chosen one's name shows in the field when
  // the value or its name changes; a value cleared elsewhere empties it, but
  // one cleared by typing keeps what was typed.
  const [sync, setSync] = useState({ value, selectedLabel });
  let shownText = text;
  if (sync.value !== value || sync.selectedLabel !== selectedLabel) {
    setSync({ value, selectedLabel });
    if (value && selected) shownText = selectedLabel;
    else if (!value && text === sync.selectedLabel) shownText = "";
    if (shownText !== text) setText(shownText);
  }
  const q = selected && shownText === selectedLabel ? "" : shownText.trim().toLowerCase();

  const create = useMutation({
    mutationFn: (name: string) => {
      if (!createConfig) return Promise.reject(new Error("creation not enabled"));
      return createConfig.mutationFn(name);
    },
    onSuccess: (item) => {
      if (createConfig) invalidate(qc, createConfig.invalidateKey);
      // Named before the refreshed list includes it.
      setText(item.name);
      setError("");
      onChange(item.id);
    },
    onError: (err: Error) => setError(err.message),
  });

  const filtered = q ? items.filter((it) => filter(it, q)) : items;
  const exactMatch = items.some((it) => getMatchName(it).toLowerCase() === q);
  const showCreate = createConfig !== undefined && q.length > 0 && !exactMatch;

  const byValue = new Map<string, T>();
  for (const it of filtered) byValue.set(getId(it), it);
  // The chosen one is an option even when the shown list leaves it out
  // (a hidden account), so the field still names it.
  if (selected && !q && !byValue.has(getId(selected))) byValue.set(getId(selected), selected);
  const options: ComboboxOption[] = [];
  // Pinned while nothing is typed; typing to find one puts the first match
  // first, so Enter takes it rather than clearing.
  if (sentinelLabel !== undefined && !q) options.push({ value: NONE, label: "" });
  if (selected && !q && !filtered.includes(selected)) options.push({ value: getId(selected), label: getLabel(selected) });
  for (const it of filtered) options.push({ value: getId(it), label: getLabel(it) });

  const chosen = value || (sentinelLabel !== undefined ? NONE : "");
  const createProp =
    showCreate && createConfig
      ? { label: createConfig.label, onCreate: (typed: string) => create.mutate(typed) }
      : undefined;

  return (
    <div
      className={cn("relative", className)}
      onBlur={(e) => {
        if (onClose && !e.currentTarget.contains(e.relatedTarget as Node | null)) onClose();
      }}
    >
      <Autocomplete
        id={id}
        aria-label={ariaLabel}
        options={options}
        value={value || null}
        text={shownText}
        onChange={(picked, option) => {
          setError("");
          // A pick reports "" as the query first; the field shows the pick.
          if (option) setText(option.label);
          onChange(picked === null || picked === NONE ? "" : picked);
        }}
        onQueryChange={(typed) => {
          setText(typed);
          setError("");
        }}
        create={createProp}
        emptyText={emptyMessage ?? "Nothing by that name."}
        placeholder={placeholder}
        autoFocus={autoFocus}
        className={cn(FIELD, inputClassName && BARE, inputClassName, error && "border-destructive")}
        renderOption={(o) => {
          const item = byValue.get(o.value);
          return (
            <>
              <Check size={13} className={cn("shrink-0", o.value === chosen ? "opacity-100" : "opacity-0")} />
              {o.value === NONE ? (
                <span className="text-muted-foreground">{sentinelLabel}</span>
              ) : item !== undefined ? (
                renderOption(item)
              ) : (
                <span className="min-w-0 truncate">{o.label}</span>
              )}
            </>
          );
        }}
      />
      <FieldError className="mt-1">{error}</FieldError>
    </div>
  );
}
