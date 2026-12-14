import { Action, ActionPanel, Icon, List, open } from "@raycast/api";
import { useMemo, useState } from "react";
import { readFileSync } from "fs";
import { homedir } from "os";
import { join } from "path";

const DOSYA = join(homedir(), "Library/Application Support/efeScore/maclar.json");
const URL_DESENI = /^#mac=([\w.-]+:\w+)$/;
const ESKI_SINIR_MS = 24 * 60 * 60 * 1000; // uygulama da 1 gün sonra atar
const CANLI_PENCERE_MS = 3 * 60 * 60 * 1000;

type Mac = { id: string; url: string; date: number; title: string; subtitle: string; keywords: string[]; canli: boolean };

// Türkçe karakter duyarsız karşılaştırma: "fenerbahce" -> Fenerbahçe
function sade(s: string): string {
  return s
    .replace(/İ/g, "i")
    .replace(/I/g, "i")
    .toLowerCase()
    .replace(/ı/g, "i")
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .replace(/ß/g, "ss");
}

function oku(): Mac[] | null {
  try {
    const j = JSON.parse(readFileSync(DOSYA, "utf8"));
    if (!j || typeof j.updated !== "number" || !Array.isArray(j.items)) return null;
    if (Date.now() - j.updated > ESKI_SINIR_MS) return null;
    const liste: Mac[] = [];
    for (const d of j.items) {
      if (!d || typeof d.url !== "string" || !URL_DESENI.test(d.url)) continue;
      if (typeof d.title !== "string" || typeof d.date !== "number") continue;
      const subtitle = typeof d.subtitle === "string" ? d.subtitle : "";
      liste.push({
        id: d.url.slice(5),
        url: d.url,
        date: d.date,
        title: d.title,
        subtitle,
        keywords: Array.isArray(d.keywords) ? d.keywords.filter((k: unknown) => typeof k === "string") : [],
        canli: /canlı/i.test(subtitle),
      });
    }
    return liste;
  } catch {
    return null;
  }
}

function bolumle(maclar: Mac[]) {
  const simdi = Date.now();
  const canli = maclar.filter((m) => m.canli).sort((a, b) => a.date - b.date);
  const digerleri = maclar.filter((m) => !m.canli);
  // Başlangıcı geçmiş ve canlı görünmeyenler son sonuç sayılır; "bitti" bilgisi alt başlıkta skorla gelir.
  const sonuc = digerleri.filter((m) => m.date + CANLI_PENCERE_MS < simdi || /\d+-\d+/.test(m.subtitle)).sort((a, b) => b.date - a.date);
  const sonucIdleri = new Set(sonuc.map((m) => m.id));
  const siradaki = digerleri.filter((m) => !sonucIdleri.has(m.id)).sort((a, b) => a.date - b.date);
  return { canli, siradaki, sonuc };
}

function eslesir(m: Mac, sorgu: string): boolean {
  const hepsi = sade([m.title, m.subtitle, ...m.keywords].join(" "));
  return sorgu.split(/\s+/).filter(Boolean).every((k) => hepsi.includes(k));
}

function Satir({ m }: { m: Mac }) {
  const tarih = new Date(m.date).toLocaleString("tr-TR", { day: "numeric", month: "short", weekday: "short", hour: "2-digit", minute: "2-digit" });
  return (
    <List.Item
      title={m.title}
      subtitle={m.subtitle}
      accessories={[{ text: tarih }]}
      actions={
        <ActionPanel>
          <Action title="efeScore'da Aç" icon={Icon.Window} onAction={() => open(`efescore://mac/${m.id}`)} />
          <Action.CopyToClipboard title="Bağlantıyı Kopyala" content={`efescore://mac/${m.id}`} shortcut={{ modifiers: ["cmd"], key: "c" }} />
        </ActionPanel>
      }
    />
  );
}

export default function Command() {
  const [arama, setArama] = useState("");
  const maclar = useMemo(oku, []);
  if (!maclar || maclar.length === 0) {
    return (
      <List>
        <List.EmptyView icon={Icon.SoccerBall} title="efeScore uygulamasını açın" description="Maç listesi bulunamadı ya da eski; uygulama açılınca yenilenir." />
      </List>
    );
  }
  const sorgu = sade(arama).trim();
  const { canli, siradaki, sonuc } = bolumle(sorgu ? maclar.filter((m) => eslesir(m, sorgu)) : maclar);
  return (
    <List filtering={false} onSearchTextChange={setArama} searchBarPlaceholder="Takım, lig ya da maç ara…">
      <List.Section title="Canlı">{canli.map((m) => <Satir key={m.id} m={m} />)}</List.Section>
      <List.Section title="Sıradaki">{siradaki.map((m) => <Satir key={m.id} m={m} />)}</List.Section>
      <List.Section title="Son sonuçlar">{sonuc.map((m) => <Satir key={m.id} m={m} />)}</List.Section>
    </List>
  );
}
