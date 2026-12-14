import { useId } from "react";
import type { ImportPreview } from "@/api/types";
import { Label } from "@/components/ui/label";
import { Select } from "@/components/ui/select";
import { AUTO_PRESET } from "./requests";

/** Which broker's export a file is read as. "Detect" names what detection
 *  found, so the detected preset is visible before anything is overridden. */
export function PresetPicker({ preview, value, disabled, onChange, fileName }: {
  preview: ImportPreview;
  value: string;
  disabled?: boolean;
  onChange: (preset: string) => void;
  fileName: string;
}) {
  const id = useId();
  const labelFor = (key: string) => preview.presets.find((p) => p.key === key)?.label ?? key;
  const detected = preview.detected_presets.map(labelFor);
  const auto =
    detected.length === 1
      ? `Detect (${detected[0]})`
      : detected.length > 1
        ? `Detect (matches ${detected.join(" and ")})`
        : "Detect (none recognised)";

  return (
    <div className="mb-3 flex flex-wrap items-center gap-2">
      <Label htmlFor={id} className="shrink-0">Broker export</Label>
      <Select
        id={id}
        value={value}
        disabled={disabled}
        onChange={(e) => onChange(e.target.value)}
        aria-label={`Broker export for ${fileName}`}
        wrapperClassName="w-60 max-w-full"
        className="h-8 text-xs"
      >
        <option value={AUTO_PRESET}>{auto}</option>
        {preview.presets.map((p) => (
          <option key={p.key} value={p.key}>{p.label}</option>
        ))}
      </Select>
    </div>
  );
}
