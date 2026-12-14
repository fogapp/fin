import { Segmented } from "@/components/ui/segmented";
import { useTransactionDefaults, PAGE_SIZE_OPTIONS } from "@/hooks/useTransactionDefaults";
import { ALL_COLUMNS, COLUMN_LABELS, GROUP_OPTIONS, SORT_FIELDS } from "@/lib/transactionTable";
import { TableDisplayPanel } from "@/fog-ui/fog/table-filter-bar";
import { SettingsSection, SettingsSubsection, SettingsResetButton } from "@/pages/settings/SettingsSection";
import { SettingsToggle } from "@/pages/settings/shared";

export function TransactionDefaults() {
  const d = useTransactionDefaults();

  return (
    <SettingsSection
      title="Table Defaults"
      description="Default sort, grouping, and visible columns applied when any transaction table first loads."
    >
      {/* What a table's Display popover starts from: the same panel, inline. */}
      <TableDisplayPanel
        className="w-full max-w-md p-0"
        display={{
          groupBy: { value: d.groupBy, options: GROUP_OPTIONS, onChange: d.setGroupBy },
          sort: {
            fields: SORT_FIELDS,
            primary: { key: d.primarySort.field, direction: d.primarySort.dir },
            onPrimary: (s) => d.setPrimarySort({ field: s.key, dir: s.direction }),
            secondary: d.secondarySort ? { key: d.secondarySort.field, direction: d.secondarySort.dir } : null,
            onSecondary: (s) => d.setSecondarySort(s ? { field: s.key, dir: s.direction } : null),
          },
          columns: {
            all: ALL_COLUMNS.map((key) => ({ key, label: COLUMN_LABELS[key] })),
            hidden: ALL_COLUMNS.filter((c) => !d.columns.includes(c)),
            onHiddenChange: (hidden) => d.setColumns(ALL_COLUMNS.filter((c) => !hidden.includes(c))),
          },
        }}
      />

      <SettingsSubsection label="Rows per page">
        <Segmented
          size="sm"
          value={String(d.pageSize)}
          onChange={(v) => d.setPageSize(Number(v) as typeof PAGE_SIZE_OPTIONS[number])}
          options={PAGE_SIZE_OPTIONS.map((n) => ({ value: String(n), label: String(n) }))}
        />
      </SettingsSubsection>

      <SettingsSubsection className="space-y-3">
        <SettingsToggle
          checked={d.combineMerchantDesc}
          onChange={() => d.setCombineMerchantDesc(!d.combineMerchantDesc)}
          label="Combine merchant & description"
          description="Shows one column using the merchant name, falling back to the transaction description."
        />
        {d.combineMerchantDesc && (
          <SettingsToggle
            checked={d.codeStyleFallback}
            onChange={() => d.setCodeStyleFallback(!d.codeStyleFallback)}
            label="Style description as code"
            description={
              <>
                Renders the fallback description in{" "}
                <code className="rounded bg-muted px-1 py-px font-mono text-xs">monospace</code>{" "}
                when no merchant is set.
              </>
            }
            indent
          />
        )}
      </SettingsSubsection>

      <SettingsResetButton onClick={d.reset} />
    </SettingsSection>
  );
}
