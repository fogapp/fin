import { useHashParam } from "@/hooks/useHashParam";
import { SectionRail } from "@/components/layout/SectionRail";
import { RetirementSection } from "./planning/RetirementSection";
import { GoalsSection } from "./planning/GoalsSection";

// ── Planning ──────────────────────────────────────────────────────────────────
// Forward-looking money: where retirement savings are heading (FIRE) and the
// named goals real accounts are funding. Both read the same ledger the rest
// of Fin does — nothing here is a parallel set of numbers.

const SECTIONS = [
  { id: "retirement", label: "Retirement" },
  { id: "goals",      label: "Savings Goals" },
];

export function Planning() {
  const [section, setSection] = useHashParam("section");
  const active = section === "goals" ? "goals" : "retirement";

  return (
    <SectionRail title="Planning" sections={SECTIONS} active={active} onSelect={setSection} panelClassName="overflow-y-auto">
      {active === "retirement" && <RetirementSection />}
      {active === "goals" && <GoalsSection />}
    </SectionRail>
  );
}
