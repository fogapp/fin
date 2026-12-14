import { useMemo } from "react";
import { useQuery } from "@tanstack/react-query";
import { queries } from "@/api/queries";
import type { CashTransaction } from "@/api/types";
import type { Condition } from "@/fog-ui/fog/table-engine";
import type { FilterField } from "@/fog-ui/fog/table-filter-bar";
import { CASH_CONDITION_FIELDS } from "@/lib/transactionTable";
import { AccountEditor, CategoryEditor, MerchantEditor } from "./TransactionFilterEditors";

/** A name for its id; the id's start until the list loads. */
function nameOf(list: readonly { id: string; name: string }[], id: string): string {
  return list.find((x) => x.id === id)?.name ?? `${id.slice(0, 8)}…`;
}

/**
 * The cash tables' filter fields: the engine's (lib/transactionTable), with
 * Fin's own pickers for merchant, category and account, and their pills named
 * by what the id stands for. A list loads once a pill needs it (the pickers
 * load their own when opened).
 */
export function useCashFields(conditions: readonly Condition[]): FilterField<CashTransaction>[] {
  const uses = (field: string) => conditions.some((c) => c.field === field && c.value !== "");
  const { data: merchants = [] } = useQuery({ ...queries.merchants(), enabled: uses("merchant_id") });
  const { data: categories = [] } = useQuery({ ...queries.categories(), enabled: uses("category_id") });
  const { data: accounts = [] } = useQuery({ ...queries.accounts(), enabled: uses("account_id") });

  return useMemo(() => {
    const named = (list: readonly { id: string; name: string }[]) => ({
      display: (id: string) => nameOf(list, id),
      displayText: (id: string) => nameOf(list, id),
    });
    const pickers: Record<string, Partial<FilterField<CashTransaction>>> = {
      merchant_id: { editor: (p) => <MerchantEditor {...p} />, ...named(merchants) },
      category_id: { editor: (p) => <CategoryEditor {...p} />, ...named(categories) },
      account_id: { editor: (p) => <AccountEditor {...p} />, ...named(accounts) },
    };
    return CASH_CONDITION_FIELDS.map((field) => ({ ...field, ...pickers[field.key] }));
  }, [merchants, categories, accounts]);
}
