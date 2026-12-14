import { useQuery } from "@tanstack/react-query";
import { PageHeader } from "@/components/layout/PageHeader";
import { SectionRail } from "@/components/layout/SectionRail";
import { useHashParam } from "@/hooks/useHashParam";
import { queries } from "@/api/queries";
import { HouseholdSection } from "@/pages/settings/HouseholdSection";
import { BrokersSection } from "@/pages/settings/BrokersSection";
import { DevicesSection } from "@/pages/settings/DevicesSection";
import { IssuesSection } from "@/pages/settings/IssuesSection";
import { Integrations } from "@/pages/settings/IntegrationsSection";
import { ApiTokens } from "@/pages/settings/ApiTokensSection";
import { BackupSection } from "@/pages/settings/BackupSection";
import { TransactionDefaults } from "@/pages/settings/TransactionDefaultsSection";
import { TransactionSearch } from "@/pages/settings/TransactionSearchSection";
import { TimeframeSettings } from "@/pages/settings/TimeframeSettingsSection";
import { Appearance } from "@/pages/settings/AppearanceSection";
import { MerchantsSettings } from "@/pages/settings/MerchantsSettingsSection";
import { MarketSettings } from "@/pages/settings/MarketSettingsSection";
import { WorkflowSettings } from "@/pages/settings/WorkflowSettingsSection";
import { About } from "@/pages/settings/AboutSection";

const TOPICS: { id: string; label: string }[] = [
  { id: "appearance",     label: "Appearance" },
  { id: "transactions",   label: "Transactions" },
  { id: "timeframes",     label: "Timeframes" },
  { id: "household",      label: "Household" },
  { id: "devices",        label: "Devices" },
  { id: "brokers",        label: "Brokers" },
  { id: "merchants",      label: "Merchants" },
  { id: "market",         label: "Market" },
  { id: "workflows",      label: "Workflows" },
  { id: "integrations",   label: "Integrations" },
  { id: "tokens",         label: "API Tokens" },
  { id: "backup",         label: "Backup" },
  { id: "issues",         label: "Issues" },
  { id: "about",          label: "About" },
];

// Full pages rather than inline sections: links under the tabs.
const LINKS = [
  { label: "Stats",    to: "/stats" },
  { label: "Activity", to: "/activity" },
];

export function Settings() {
  const [rawTopic, setTopic] = useHashParam("topic");
  const activeTopic = rawTopic ?? TOPICS[0].id;
  const { data: issues = [] } = useQuery(queries.issues());
  const issueCount = issues.length;

  const sections = TOPICS.map((t) => ({
    id: t.id,
    label: t.label,
    count: t.id === "issues" ? issueCount : undefined,
  }));

  return (
    <SectionRail
      title="Settings"
      sections={sections}
      links={LINKS}
      active={activeTopic}
      onSelect={setTopic}
      panelClassName={activeTopic === "integrations" ? "flex overflow-hidden" : "overflow-y-auto"}
    >
      {activeTopic === "integrations" ? (
        <Integrations />
      ) : (
        <>
          <div className="hidden md:block">
            <PageHeader
              level={1}
              title={TOPICS.find((t) => t.id === activeTopic)?.label ?? "Settings"}
            />
          </div>
          <div className="space-y-6 p-6 max-w-3xl">
            {activeTopic === "appearance"     && <Appearance />}
            {activeTopic === "transactions"   && <><TransactionDefaults /><TransactionSearch /></>}
            {activeTopic === "timeframes"     && <TimeframeSettings />}
            {activeTopic === "household"      && <HouseholdSection />}
            {activeTopic === "devices"        && <DevicesSection />}
            {activeTopic === "brokers"        && <BrokersSection />}
            {activeTopic === "merchants"      && <MerchantsSettings />}
            {activeTopic === "market"         && <MarketSettings />}
            {activeTopic === "workflows"      && <WorkflowSettings />}
            {activeTopic === "tokens"         && <ApiTokens />}
            {activeTopic === "backup"         && <BackupSection />}
            {activeTopic === "issues"         && <IssuesSection />}
            {activeTopic === "about"          && <About />}
          </div>
        </>
      )}
    </SectionRail>
  );
}
