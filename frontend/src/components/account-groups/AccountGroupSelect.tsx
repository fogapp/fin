import { useQuery } from "@tanstack/react-query";
import { queries } from "@/api/queries";
import { Select } from "@/components/ui/select";
import { cn } from "@/lib/utils";

// ── Account group picker ──────────────────────────────────────────────────────
// The shared "All accounts / <group>" control on the views that take an
// account scope; pair it with useAccountGroupScope for the selection.

/** "All accounts" or one account group. Renders nothing until the household
 *  has a group to pick. */
export function AccountGroupSelect({ value, onChange, className }: {
  value: string | null;
  onChange: (id: string | null) => void;
  className?: string;
}) {
  const { data: groups = [] } = useQuery(queries.accountGroups());
  if (groups.length === 0) return null;

  return (
    <Select
      aria-label="Account group"
      value={value ?? ""}
      onChange={(e) => onChange(e.target.value || null)}
      wrapperClassName={cn("w-44", className)}
      className="h-8"
    >
      <option value="">All accounts</option>
      {groups.map((g) => (
        <option key={g.id} value={g.id}>{g.name}</option>
      ))}
    </Select>
  );
}
