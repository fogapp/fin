import { useQuery } from "@tanstack/react-query";
import { queries } from "@/api/queries";
import { MerchantCombobox } from "@/components/MerchantCombobox";
import { AccountCombobox } from "@/components/AccountCombobox";
import type { FieldEditorProps } from "@/fog-ui/fog/table-filter-bar";

// Fin's pickers for the filter values that need looking up (transactionFilterFields).
// Each loads its list only once it's opened, and a pill names what its id stands for.

const ROW = "flex w-full items-center px-3 py-2 text-left text-sm transition-colors hover:bg-accent focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-primary";

export function MerchantEditor({ value, onCommit }: FieldEditorProps) {
  const { data: merchants = [] } = useQuery(queries.merchants());
  return (
    // The editor sits in fog-ui's padded box; "No merchant" spans it as a row.
    <div className="-m-2">
      <button type="button" onClick={() => onCommit("", "blank")} className={`${ROW} border-b text-muted-foreground`}>
        No merchant
      </button>
      <div className="p-2">
        <MerchantCombobox
          value={value}
          onChange={(id) => { if (id) onCommit(id, "equals"); }}
          merchants={merchants}
          placeholder="Search merchant…"
        />
      </div>
    </div>
  );
}

export function CategoryEditor({ onCommit }: FieldEditorProps) {
  const { data: categories = [] } = useQuery(queries.categories());
  return (
    <ul className="-m-2 max-h-72 overflow-y-auto py-1">
      {categories.filter((c) => c.parent_id === null).map((c) => (
        <li key={c.id}>
          <button type="button" onClick={() => onCommit(c.id, "equals")} className={ROW}>{c.name}</button>
        </li>
      ))}
    </ul>
  );
}

export function AccountEditor({ value, onCommit }: FieldEditorProps) {
  const { data: accounts = [] } = useQuery(queries.accounts());
  return (
    <AccountCombobox
      value={value}
      onChange={(id) => { if (id) onCommit(id, "equals"); }}
      accounts={accounts}
      allowCreate={false}
      placeholder="Search account…"
    />
  );
}
