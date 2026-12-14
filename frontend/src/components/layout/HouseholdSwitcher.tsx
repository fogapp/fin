import { useQuery, useQueryClient } from "@tanstack/react-query";
import { Check, Plus } from "lucide-react";
import { useNavigate } from "react-router-dom";
import { queries } from "@/api/queries";
import { api } from "@/api/client";
import { useAuth } from "@/hooks/useAuth";
import { flushPreferences } from "@/hooks/usePreferences";
import { DropdownMenuItem, DropdownMenuLabel, DropdownMenuSeparator } from "@/fog-ui/ui/dropdown-menu";
import type { Household } from "@/api/types";

interface SwitchResponse {
  token: string;
  household: { id: string; name: string; role: string };
}

/**
 * Switching household, in the account menu of the sidebar's dock: the
 * person's households, the current one ticked, and a way to make another.
 * Someone with only one household sees none of it.
 */
export function HouseholdMenuItems({ onNavigate }: { onNavigate?: () => void }) {
  const { data: households = [] } = useQuery(queries.households());
  const { login } = useAuth();
  const qc = useQueryClient();
  const navigate = useNavigate();

  const active = households.find((h) => h.active);
  if (households.length < 2 || !active) return null;

  async function switchTo(household: Household) {
    await flushPreferences();
    const res = await api.post<SwitchResponse>("/auth/switch_household", { household_id: household.id });
    login(res.token);
    // Drop every cached query — they were fetched under the old household's
    // scope and would surface stale data otherwise.
    qc.clear();
  }

  return (
    <>
      <DropdownMenuLabel className="text-xs font-normal text-muted-foreground">Switch household</DropdownMenuLabel>
      {households.map((h) => (
        <HouseholdRow
          key={h.id}
          household={h}
          isActive={h.id === active.id}
          onSelect={h.id === active.id ? undefined : () => void switchTo(h)}
        />
      ))}
      <DropdownMenuSeparator />
      <DropdownMenuItem
        className="text-muted-foreground"
        onSelect={() => {
          onNavigate?.();
          navigate("/settings#topic=household");
        }}
      >
        <Plus aria-hidden />
        Create new household
      </DropdownMenuItem>
    </>
  );
}

function HouseholdRow({ household, isActive, onSelect }: {
  household: Household; isActive?: boolean; onSelect?: () => void;
}) {
  return (
    <DropdownMenuItem
      onSelect={onSelect}
      className={`justify-between ${isActive ? "text-foreground" : "text-muted-foreground"}`}
    >
      <div className="min-w-0">
        <p className="truncate font-medium">{household.name}</p>
        <p className="text-caption uppercase tracking-wider text-muted-foreground">{household.role}</p>
      </div>
      {isActive && <Check className="text-primary" aria-hidden />}
    </DropdownMenuItem>
  );
}
