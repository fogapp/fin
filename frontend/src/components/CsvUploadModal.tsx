import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { queries } from "@/api/queries";
import { Dialog, DialogContent, DialogHeader } from "@/components/ui/dialog";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/fog-ui/ui/tabs";
import { PILL_TAB_LIST, pillTab } from "@/components/ui/pill";
import { CsvFileImport } from "@/components/import/CsvFileImport";
import { OfficeSheetImport } from "@/components/import/OfficeSheetImport";
import { SpreadsheetFormatGuide } from "@/components/import/SpreadsheetFormatGuide";

type Source = "office" | "upload";

interface Props {
  accountId: string;
  accountName: string;
  onClose: () => void;
}

/** Imports transactions into one account: from a spreadsheet in Office, or
 *  from CSV files (bank exports, or a sheet saved as CSV). Either way each
 *  source is checked before it's imported, and the format guide says how to
 *  fix one that doesn't pass. */
export function CsvUploadModal({ accountId, accountName, onClose }: Props) {
  const { data: office } = useQuery(queries.officeConfiguration());
  const officeOn = office?.configured ?? false;
  const [chosen, setChosen] = useState<Source | null>(null);
  const source: Source = chosen ?? (officeOn ? "office" : "upload");
  const [guideOpen, setGuideOpen] = useState(false);
  const [busy, setBusy] = useState(false);

  const body = source === "office" ? (
    <OfficeSheetImport accountId={accountId} onClose={onClose} onNeedsFormat={() => setGuideOpen(true)} />
  ) : (
    <CsvFileImport accountId={accountId} onClose={onClose} onBusy={setBusy} onNeedsFormat={() => setGuideOpen(true)} />
  );

  return (
    <Dialog open onOpenChange={(open) => { if (!open && !busy) onClose(); }}>
      <DialogContent size="lg">
        <DialogHeader title="Import transactions" />

        {/* With Office on, the two sources are tabs: the strip, then the
            chosen source's import below the format guide. While an upload
            runs, the other source can't be chosen. */}
        <Tabs value={source} onValueChange={(next) => { if (!busy) setChosen(next as Source); }} className="block">
          <div className="space-y-3 px-5 pb-3 pt-4">
            <p className="text-xs text-muted-foreground">{accountName}</p>
            {officeOn && (
              <TabsList variant="line" aria-label="Import from" className={PILL_TAB_LIST}>
                <TabsTrigger value="office" disabled={busy && source !== "office"} className={pillTab("sm")}>From Office</TabsTrigger>
                <TabsTrigger value="upload" disabled={busy && source !== "upload"} className={pillTab("sm")}>Upload CSV</TabsTrigger>
              </TabsList>
            )}
            <SpreadsheetFormatGuide open={guideOpen} onToggle={() => setGuideOpen((o) => !o)} />
          </div>

          {officeOn ? (
            <TabsContent value={source} className="block">{body}</TabsContent>
          ) : (
            body
          )}
        </Tabs>
      </DialogContent>
    </Dialog>
  );
}
