import { useQuery } from "@tanstack/react-query";
import { queries } from "@/api/queries";
import { useHashParam } from "@/hooks/useHashParam";

// The views that take an account scope (Portfolio, Net Worth) narrow to an
// account group through one `#group=<id>` hash param, so a group picked on one
// Investments section carries to the next and survives a reload.

/** The selected group id (null for the whole household) and its setter. A
 *  group that no longer exists reads as no selection. */
export function useAccountGroupScope(): [string | null, (id: string | null) => void] {
  const [raw, setRaw] = useHashParam("group", { replace: true });
  const { data: groups } = useQuery(queries.accountGroups());
  // Until the list loads, trust the URL; once it has, drop a stale id.
  const value = raw && groups && !groups.some((g) => g.id === raw) ? null : raw;
  return [value, setRaw];
}
