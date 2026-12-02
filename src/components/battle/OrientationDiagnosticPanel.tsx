"use client";

import { useEffect, useState } from "react";
import {
  getOrientationDiagnosticRecords,
  ORIENTATION_DIAGNOSTIC_EVENT
} from "@/lib/battle/orientationDiagnostics";

export function OrientationDiagnosticPanel() {
  const [records, setRecords] = useState<string[]>([]);
  useEffect(() => {
    const update = () => setRecords(getOrientationDiagnosticRecords());
    update();
    window.addEventListener(ORIENTATION_DIAGNOSTIC_EVENT, update);
    return () => window.removeEventListener(ORIENTATION_DIAGNOSTIC_EVENT, update);
  }, []);
  return (
    <details
      onClick={(event) => event.stopPropagation()}
      style={{ position: "fixed", right: 8, bottom: 8, zIndex: 300,
        maxWidth: "min(640px, 90vw)", padding: 8, background: "#fef3c7", color: "#713f12" }}
    >
      <summary>カード向き診断：有効（{records.length}件）</summary>
      <p>最新100件。下の記録を選択してコピーできます。</p>
      <textarea readOnly aria-label="カード向きの診断記録" value={records.join("\n")}
        style={{ width: "min(600px, 85vw)", height: 220, color: "#0f172a", background: "white" }}
        onFocus={(event) => event.currentTarget.select()} />
    </details>
  );
}
