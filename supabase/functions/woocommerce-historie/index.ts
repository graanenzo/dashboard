// Eenmalig: haalt alle WooCommerce-bestellingen op in public.webshop_historie.
// Alleen lezen in WooCommerce. Aanroepen met header x-sync-geheim en {"pagina": 1}; herhaal met
// "volgende" uit het antwoord tot die null is.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const WINKEL = "https://graanenzo.nl";
const json = (status: number, body: unknown) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const rond = (v: unknown) => Math.round(Number(v || 0) * 100) / 100;

// Zelfde regelopbouw als woocommerce-sync, zodat de productkoppelingen ook hier werken.
function naarRij(o: any) {
  const regels = o.line_items || [];
  return {
    woo_id: o.id,
    ordernummer: String(o.number || o.id),
    besteld_om: (o.date_created_gmt || o.date_created) + "Z",
    status: o.status,
    betaald_op: o.date_paid_gmt ? o.date_paid_gmt + "Z" : null,
    subtotaal: rond(regels.reduce((t: number, r: any) => t + Number(r.subtotal || 0) + Number(r.subtotal_tax || 0), 0)),
    verzendkosten: rond(Number(o.shipping_total || 0) + Number(o.shipping_tax || 0)),
    totaal: rond(o.total),
    regels: regels.map((r: any) => {
      const extra = (r.meta_data || [])
        .filter((m: any) => m.display_key && !String(m.key || "").startsWith("_") && m.display_value && !String(r.name).includes(String(m.display_value)))
        .map((m: any) => `${String(m.display_key).replace(/:$/, "")}: ${String(m.display_value).replace(/<[^>]+>/g, "")}`);
      return { product: [r.name, ...extra].join(" – "), aantal: Number(r.quantity) || 1, prijs: rond(Number(r.total) + Number(r.total_tax)) };
    }),
  };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json(405, { fout: "Alleen POST" });
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const { data: toegang } = await sb.rpc("woo_sync_geheim_ok", { p: req.headers.get("x-sync-geheim") ?? "" });
  if (toegang !== true) return json(401, { fout: "Geen toegang" });
  const sleutel = Deno.env.get("WOO_CONSUMER_KEY"), geheim = Deno.env.get("WOO_CONSUMER_SECRET");
  if (!sleutel || !geheim) return json(500, { fout: "WooCommerce-sleutel ontbreekt" });

  let pagina = Number((await req.json().catch(() => ({}))).pagina) || 1;
  let paginas = pagina, opgeslagen = 0, totaal = 0;
  const start = Date.now();
  try {
    // Stopt na ruim anderhalve minuut, zodat de functie niet wordt afgebroken.
    while (pagina <= paginas && Date.now() - start < 90000) {
      const url = new URL(`${WINKEL}/wp-json/wc/v3/orders`);
      url.searchParams.set("status", "any"); // de winkel gebruikt ook eigen statussen (verzonden); filteren gebeurt bij het tellen
      url.searchParams.set("orderby", "date");
      url.searchParams.set("order", "asc");
      url.searchParams.set("per_page", "100");
      url.searchParams.set("page", String(pagina));
      const r = await fetch(url, {
        headers: { Authorization: "Basic " + btoa(`${sleutel}:${geheim}`), Accept: "application/json", "User-Agent": "GraanEnZo-Verpakken/1.0" },
        signal: AbortSignal.timeout(45000),
      });
      if (!r.ok) throw new Error(`WooCommerce gaf code ${r.status}: ${(await r.text()).slice(0, 200)}`);
      paginas = Number(r.headers.get("X-WP-TotalPages") || 1);
      totaal = Number(r.headers.get("X-WP-Total") || 0);
      const rijen = (await r.json()).map(naarRij);
      if (rijen.length) {
        const { error } = await sb.from("webshop_historie").upsert(rijen, { onConflict: "woo_id" });
        if (error) throw new Error(error.message);
      }
      opgeslagen += rijen.length;
      pagina++;
    }
  } catch (e) {
    return json(502, { fout: String((e as Error).message ?? e), pagina, opgeslagen });
  }
  return json(200, { opgeslagen, totaal, paginas, volgende: pagina <= paginas ? pagina : null });
});
