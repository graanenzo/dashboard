// Edge Function "woocommerce-prijs-sync": zet prijswijzigingen uit de artikellijst in WooCommerce.
// De database zet ze klaar in webshop_prijs_wijzigingen; pg_cron roept deze functie elke minuut aan als er iets openstaat.
// Een verschil van meer dan 25% wacht op akkoord in het dashboard. Een actieprijs blijft staan.
// Toegang: alleen het geheim uit de Vault (header x-sync-geheim).
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const WINKEL = "https://graanenzo.nl";
const GRENS = 0.25;
const MAX_POGINGEN = 5;
const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const bedrag = (v: unknown) => (v === "" || v == null || isNaN(Number(v)) ? null : Math.round(Number(v) * 100) / 100);

type Regel = { id: number; woo_id: number; parent_id: number | null; type: string; naam: string; prijs_nieuw: number; goedgekeurd: boolean; pogingen: number };
class Definitief extends Error {}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { fout: "Alleen POST" });
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const geheimKop = req.headers.get("x-sync-geheim");
  const { data: ok } = geheimKop ? await sb.rpc("woo_sync_geheim_ok", { p: geheimKop }) : { data: false };
  if (ok !== true) return json(401, { fout: "Geen toegang" });

  const sleutel = Deno.env.get("WOO_CONSUMER_KEY"), geheim = Deno.env.get("WOO_CONSUMER_SECRET");
  if (!sleutel || !geheim) return json(500, { fout: "WooCommerce-sleutel ontbreekt" });
  const woo = async (pad: string, prijs?: number) => {
    const r = await fetch(`${WINKEL}/wp-json/wc/v3/${pad}`, {
      method: prijs == null ? "GET" : "PUT",
      headers: { Authorization: "Basic " + btoa(`${sleutel}:${geheim}`), Accept: "application/json", "Content-Type": "application/json", "User-Agent": "GraanEnZo-Dashboard/1.0" },
      body: prijs == null ? undefined : JSON.stringify({ regular_price: prijs.toFixed(2) }),
      signal: AbortSignal.timeout(20000),
    });
    const j = await r.json().catch(() => ({}));
    if (r.status === 404) throw new Definitief("Product staat niet meer in de webshop");
    if (!r.ok) throw new Error(`WooCommerce gaf code ${r.status}: ${j.message ?? ""}`);
    return { prijs: bedrag(j.price), normaal: bedrag(j.regular_price), actie: bedrag(j.sale_price), gewijzigd: j.date_modified_gmt ? j.date_modified_gmt + "Z" : null };
  };

  // Weinig tegelijk: elke regel is hooguit twee aanroepen van 20 seconden en moet ruim binnen 5 minuten klaar zijn.
  const { data, error } = await sb.rpc("webshop_prijs_claim", { p_max: 5 });
  if (error) return json(500, { fout: error.message });
  const telling: Record<string, number> = {};
  for (const r of (data ?? []) as Regel[]) {
    const nieuw = Number(r.prijs_nieuw);
    let status = "gelukt", fout: string | null = null, oud: number | null = null, actie: number | null = null;
    let geschreven = false;
    try {
      if (r.type === "variable") throw new Definitief("Product met varianten: koppel de losse varianten");
      const pad = r.type === "variation" && r.parent_id ? `products/${r.parent_id}/variations/${r.woo_id}` : `products/${r.woo_id}`;
      let nu = await woo(pad);
      oud = nu.normaal;
      actie = nu.actie;
      if (oud === nieuw) status = "gelijk";
      else if (!r.goedgekeurd && (!oud || Math.abs(nieuw - oud) / oud > GRENS)) status = "wacht";
      else {
        geschreven = true;
        nu = await woo(pad, nieuw);
        if (nu.normaal !== nieuw) throw new Error("De webshop heeft de prijs niet overgenomen");
        actie = nu.actie;
      }
      if (status !== "wacht") {
        await sb.from("webshop_producten").update({ prijs: nu.prijs, normale_prijs: nu.normaal, actieprijs: nu.actie, gewijzigd_op: nu.gewijzigd }).eq("woo_id", r.woo_id);
      }
    } catch (e) {
      fout = String((e as Error).message ?? e);
      status = e instanceof Definitief || r.pogingen >= MAX_POGINGEN ? "mislukt" : "nieuw";
    }
    if (geschreven) {
      await sb.from("webshop_prijs_log").insert({ woo_id: r.woo_id, naam: r.naam, oude_prijs: oud, nieuwe_prijs: nieuw, door: "automatisch", gelukt: status === "gelukt", fout });
    }
    const klaar = await sb.rpc("webshop_prijs_klaar", { p_id: r.id, p_status: status, p_oud: oud, p_actie: actie, p_fout: fout });
    if (klaar.error) console.error("Uitkomst bewaren lukte niet", r.id, klaar.error.message);
    telling[status] = (telling[status] ?? 0) + 1;
  }
  return json(200, telling);
});
