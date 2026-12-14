import { ExternalLink, X } from "lucide-react";
import { useTransactionMutations } from "@/hooks/mutations/useTransactionMutations";
import type { CashTransaction } from "@/api/types";
import { Hint } from "@/fog-ui/fog/hint";

/** A transaction's links to its paperwork in other apps — the receipt email,
 *  the record a filing app kept — as chips that open the linked page in a new
 *  tab. Shared by the transaction drawer and the detail page. Links are left
 *  by other apps through the API; a person can only remove one here. Renders
 *  nothing for a transaction with no links. */
export function TransactionLinks({ tx, label = "Links" }: { tx: CashTransaction; label?: string | null }) {
  const { removeLink } = useTransactionMutations(tx.id);
  // Rows cached before links existed, and older fixtures, carry no array.
  const links = tx.links ?? [];

  if (links.length === 0) return null;

  return (
    <div className="space-y-2">
      {label && <p className="text-xs font-medium text-muted-foreground">{label}</p>}
      <ul className="flex flex-wrap gap-1.5">
        {links.map((link) => (
          <li
            key={link.id}
            className="flex max-w-full items-center gap-1 rounded-full border border-border bg-muted/30 py-0.5 pl-2.5 pr-1.5 text-xs"
          >
            <a
              href={link.url}
              target="_blank"
              rel="noopener noreferrer"
              title={`Open in ${link.app}: ${link.label}`}
              className="group flex min-w-0 items-center gap-1.5 rounded hover:text-primary focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary"
            >
              <span className="shrink-0 font-medium capitalize text-muted-foreground group-hover:text-primary">{link.app}</span>
              <span className="min-w-0 truncate">{link.label}</span>
              <ExternalLink size={10} aria-hidden className="shrink-0 text-muted-foreground group-hover:text-primary" />
            </a>
            <Hint text="Remove link">
              <button
                onClick={() => removeLink.mutate(link.id)}
                disabled={removeLink.isPending}
                className="shrink-0 rounded-full opacity-50 hover:opacity-100 transition-opacity focus-visible:opacity-100 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-primary disabled:opacity-30"
                aria-label={`Remove link ${link.label}`}
              >
                <X size={10} />
              </button>
            </Hint>
          </li>
        ))}
      </ul>
    </div>
  );
}
