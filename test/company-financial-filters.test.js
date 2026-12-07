const assert = require("node:assert/strict");
const { readFileSync } = require("node:fs");
const { join } = require("node:path");
const { test } = require("node:test");
const vm = require("node:vm");

const read = (file) => readFileSync(join(__dirname, "..", file), "utf8");
const scripts = ["js/utils/format.js", "js/components/ui.js", "app.js"].map(read);
const pages = {
    daily: "relatorio_Diario.html",
    weekly: "fechamento_Semanal.html",
    fortnight: "fechamento_Quinzenal.html"
};

function route(id, driverId, data, empresa, saida, retornados, valorPacote, desconto = 0, pagamento = "Pendente", dataPagamento) {
    return {
        id, driverId, data, empresa, saida, retornados, valorPacote, desconto, pagamento, dataPagamento,
        status: "Fechado", entregues: saida - retornados
    };
}

const seed = {
    settings: { empresas: ["Alfa", "Beta", "Sem movimento"] },
    drivers: [{ id: "d1", nome: "Ari" }, { id: "d2", nome: "Bia" }, { id: "d3", nome: "Caio" }],
    routes: [
        route("a", "d1", "2026-11-04", "Alfa", 10, 2, 2, 3, "Pago", "2026-11-18"),
        { ...route("a-open", "d2", "2026-11-04", "Alfa", 5, 0, 2), status: "Aberto", entregues: 0 },
        route("b", "d1", "2026-11-04", "Beta", 7, 1, 3, 1),
        route("h", "d2", "2026-11-04", "Histórica", 4, 0, 4, 2, "Pago"),
        route("u", "d3", "2026-11-04", null, 8, 3, 2),
        route("u-blank", "d3", "2026-11-04", "  ", 0, 0, 2),
        route("b-paid", "d2", "2026-10-31", "Beta", 5, 1, 2, 0, "Pago", "2026-11-04"),
        route("a-prev", "d2", "2026-11-02", "Alfa", 6, 3, 2, 9),
        route("b-next", "d3", "2026-11-10", "Beta", 3, 1, 3)
    ],
    recebimentos: [
        { data: "2026-11-03", empresa: "Alfa", valor: 100 },
        { data: "2026-11-04", empresa: "Beta", valor: 60 },
        { data: "2026-11-04", empresa: "Histórica", valor: 15 },
        { data: "2026-11-04", empresa: " ", valor: 9 },
        { data: "2026-11-04", valor: 6 },
        { data: "2026-11-05", empresa: "Só nos recebimentos", valor: 20 },
        { data: "2026-11-18", empresa: "Alfa", valor: 75 }
    ],
    entradasGalpao: [{ data: "2026-11-04", empresa: "Só no estoque", quantidade: 500 }]
};

function element() {
    const events = new Map();
    return {
        value: "",
        classList: { toggle() {} },
        addEventListener(name, listener) {
            events.set(name, [...(events.get(name) || []), listener]);
        },
        dispatch(name, event) {
            for (const listener of events.get(name) || []) listener(event);
        }
    };
}

function pageHarness(page, data = seed, baselineApp) {
    const markup = read(pages[page]);
    const fields = new Map();
    for (const [, name, value] of markup.matchAll(/\b(data-[\w-]+)(?:="([^"]*)")?/g)) {
        fields.set(value === undefined ? `[${name}]` : `[${name}="${value}"]`, element());
    }
    if (baselineApp) fields.delete("[data-report-company]");
    const field = (selector) => fields.get(selector);
    const receipt = field('[data-form="receipt"]');
    if (receipt) receipt.elements = { namedItem: () => element() };
    const downloads = [];
    const document = {
        ...element(),
        body: { dataset: { page: markup.match(/data-page="([^"]+)"/)[1] }, classList: { toggle() {} }, appendChild() {} },
        querySelector: (selector) => field(selector)
            || [...fields].find(([name]) => name.startsWith(`${selector.slice(0, -1)}=`))?.[1] || null,
        querySelectorAll: (selector) => field(selector) ? [field(selector)] : [],
        createElement: () => ({
            click() { downloads.at(-1).filename = this.download; },
            remove() {}
        })
    };
    const context = vm.createContext({
        window: {}, document, Blob, TextEncoder, setTimeout: () => {},
        URL: {
            createObjectURL(blob) {
                downloads.push({ blob });
                return "blob:teste";
            },
            revokeObjectURL() {}
        },
        fixture: { user: "admin@exemplo.test", role: "admin", ...structuredClone(data) }
    });
    for (const script of [scripts[0], scripts[1], baselineApp || scripts[2]]) vm.runInContext(script, context);
    vm.runInContext("state = { ...state, ...fixture }; renderPage();", context);
    const change = (selector, value) => {
        field(selector).value = value;
        field(selector).dispatch("change");
    };
    if (page === "daily") change("[data-report-date]", "2026-11-04");
    if (page === "weekly") change("[data-week-start]", "2026-11-02");
    if (page === "fortnight") {
        change("[data-fortnight-month]", "2026-11");
        change("[data-fortnight-half]", "1");
    }
    return {
        field, change, downloads, document, context,
        pick: (value) => change("[data-report-company]", value),
        text: (attribute, keys) => keys.map((key) => field(`[data-${attribute}="${key}"]`).textContent),
        click: (selector) => document.dispatch("click", { target: { closest: (target) => target === selector ? field(selector) : null } })
    };
}

const company = (name) => `company:${name}`;
const groups = [company("Alfa"), company("Beta"), company("Histórica"), "unassigned"];
const dailyFields = ["out", "delivered", "failed", "rate"];
const performanceFields = ["daily", "weekly", "fortnight"];
const weekFields = ["delivered", "returned", "value", "drivers"];
const fortnightFields = ["received", "paid", "pending", "delivered", "result"];
const numeric = (value) => typeof value === "number" ? value : Number(value.replace(/[R$\s.]/g, "").replace(",", "."));
const amounts = (page, report, fields) => page.text(report, fields).map(numeric);
const addRows = (rows) => rows[0].map((_, column) => rows.reduce((total, row) => total + row[column], 0));

test("relatório diário filtra tabelas, saídas abertas e as três janelas de performance", () => {
    const page = pageHarness("daily");
    const select = page.field("[data-report-company]");
    assert.equal(select.value, "");
    assert.match(select.innerHTML, /Todas as empresas.*Alfa.*Beta.*Histórica.*Sem movimento.*Sem empresa/s);
    assert.doesNotMatch(select.innerHTML, /Só no estoque|Só nos recebimentos/);
    assert.deepEqual(page.text("report", dailyFields), [34, 23, 6, "20,7%"]);
    assert.deepEqual(page.text("performance", performanceFields), ["79,3%", "75,0%", "73,7%"]);

    const expected = [
        [[15, 8, 2, "20,0%"], ["80,0%", "68,8%", "68,8%"], "Alfa"],
        [[7, 6, 1, "14,3%"], ["85,7%", "83,3%", "80,0%"], "Beta"],
        [[4, 4, 0, "0,0%"], ["100,0%", "100,0%", "100,0%"], "Histórica"],
        [[8, 5, 3, "37,5%"], ["62,5%", "62,5%", "62,5%"], "Sem empresa"]
    ];
    const totals = groups.map((selection, index) => {
        page.pick(selection);
        assert.deepEqual(page.text("report", dailyFields), expected[index][0]);
        assert.deepEqual(page.text("performance", performanceFields), expected[index][1]);
        for (const selector of ["[data-report-company-table]", "[data-report-driver-table]"]) {
            const html = page.field(selector).innerHTML;
            assert.ok(html.includes(expected[index][2]));
            assert.doesNotMatch(html, new RegExp(expected.filter((_, other) => other !== index).map((row) => row[2]).join("|")));
        }
        assert.equal(page.field("[data-report-note]").hidden, index !== 0);
        return page.text("report", dailyFields).slice(0, 3);
    });
    assert.deepEqual(addRows(totals), [34, 23, 6]);
    page.pick(company("Sem movimento"));
    assert.deepEqual(page.text("report", dailyFields), [0, 0, 0, "-"]);
    assert.match(page.field("[data-report-company-table]").innerHTML, /Nenhuma saída/);
    page.pick("");
    assert.deepEqual(page.text("report", dailyFields), [34, 23, 6, "20,7%"]);
});

test("o semanal reconcilia pacotes e dinheiro e deduplica o entregador no consolidado", () => {
    const page = pageHarness("weekly");
    assert.deepEqual(amounts(page, "week", weekFields), [26, 9, 54, 3]);
    const expected = [[11, 5, 13, 2], [6, 1, 17, 1], [4, 0, 14, 1], [5, 3, 10, 1]];
    const totals = groups.map((selection, index) => {
        page.pick(selection);
        const figures = amounts(page, "week", weekFields);
        assert.deepEqual(figures, expected[index]);
        return figures;
    });
    assert.deepEqual(addRows(totals), [26, 9, 54, 5]);
    const weeklyPackages = () => vm.runInContext("weekData().days.reduce((sum, day) => sum + day.saidas, 0)", page.context);
    const packagesByCompany = groups.map((selection) => {
        page.pick(selection);
        return weeklyPackages();
    });
    assert.deepEqual(packagesByCompany, [16, 7, 4, 8]);
    page.pick("");
    assert.equal(weeklyPackages(), 35);
    page.pick(company("Alfa"));
    assert.match(page.field("[data-week-table]").innerHTML, /Alfa/);
    assert.match(page.field("[data-week-routes-table]").innerHTML, /Alfa/);
    assert.doesNotMatch(page.field("[data-week-routes-table]").innerHTML, /Beta|Histórica|Sem empresa|Caio/);
    assert.equal(weeklyPackages(), 16);
    page.change("[data-week-start]", "2026-11-09");
    assert.deepEqual(amounts(page, "week", weekFields), [0, 0, 0, 0]);
    assert.equal(page.field("[data-report-company]").value, company("Alfa"));
});

async function xlsxSheet(blob) {
    const zip = Buffer.from(await blob.arrayBuffer());
    for (let offset = 0; zip.readUInt32LE(offset) === 0x04034b50;) {
        const size = zip.readUInt32LE(offset + 18);
        const fileLength = zip.readUInt16LE(offset + 26);
        const nameStart = offset + 30;
        const name = zip.toString("utf8", nameStart, nameStart + fileLength);
        const dataStart = nameStart + fileLength + zip.readUInt16LE(offset + 28);
        if (name === "xl/worksheets/sheet1.xml") return zip.toString("utf8", dataStart, dataStart + size);
        offset = dataStart + size;
    }
    assert.fail("Planilha não encontrada");
}

test("o Excel gerado contém apenas as rotas selecionadas e o total correspondente", async () => {
    const page = pageHarness("weekly");
    page.pick(company("Alfa"));
    page.click("[data-export-week]");
    const [{ filename, blob }] = page.downloads;
    assert.equal(filename, "fechamento-semanal-2026-11-02-a-2026-11-08.xlsx");
    const sheet = await xlsxSheet(blob);
    assert.match(sheet, />Alfa<.*>Alfa</s);
    assert.doesNotMatch(sheet, />Beta<|>Histórica<|>Sem empresa<|>Caio</);
    assert.match(sheet, /<c r="L4"[^>]*><v>16<\/v><\/c>/);
    assert.match(sheet, /<c r="O4"[^>]*><v>13<\/v><\/c>/);

    page.pick("unassigned");
    page.click("[data-export-week]");
    const unassigned = await xlsxSheet(page.downloads[1].blob);
    assert.match(unassigned, />Sem empresa</);
    assert.doesNotMatch(unassigned, />Alfa<|>Beta<|>Histórica</);
});

test("o quinzenal separa recebidos, pagos e pendentes respeitando a data de cada indicador", () => {
    const page = pageHarness("fortnight");
    const receiptCompany = page.field("[data-company-select]");
    receiptCompany.value = "Beta";
    assert.match(page.field("[data-report-company]").innerHTML, /Só nos recebimentos/);
    assert.deepEqual(amounts(page, "fortnight", fortnightFields), [210, 22, 33, 28, 188]);
    const expected = [
        [100, 0, 0, 11, 100], [60, 8, 23, 8, 52], [15, 14, 0, 4, 1],
        [15, 0, 10, 5, 15], [20, 0, 0, 0, 20]
    ];
    const totals = [...groups, company("Só nos recebimentos")].map((selection, index) => {
        page.pick(selection);
        const figures = amounts(page, "fortnight", fortnightFields);
        assert.deepEqual(figures, expected[index]);
        return figures;
    });
    assert.deepEqual(addRows(totals), [210, 22, 33, 28, 188]);
    assert.equal(receiptCompany.value, "Beta");
    page.pick("unassigned");
    assert.equal(page.field("[data-fortnight-receipt-count]").textContent, "2 recebimentos");
    assert.match(page.field("[data-fortnight-company-table]").innerHTML, /Sem empresa/);
    assert.doesNotMatch(page.field("[data-fortnight-company-table]").innerHTML, /Alfa|Beta/);
    page.pick(company("Alfa"));
    page.change("[data-fortnight-half]", "2");
    assert.deepEqual(amounts(page, "fortnight", fortnightFields), [75, 13, 0, 0, 62]);
    assert.match(page.field("[data-fortnight-driver-table]").innerHTML, /Ari/);
});

test("rótulos reservados e nomes com caracteres HTML não colidem com opções especiais", () => {
    const named = route("named", "d1", "2026-11-04", "Sem empresa", 1, 0, 1);
    const unusual = route("unusual", "d1", "2026-11-04", '<Teste "A"> & B', 2, 0, 1);
    const page = pageHarness("daily", { ...seed, routes: [...seed.routes, named, unusual] });
    assert.match(page.field("[data-report-company]").innerHTML, /value="company:Sem empresa">Sem empresa \(empresa\)/);
    assert.match(page.field("[data-report-company]").innerHTML, /&lt;Teste &quot;A&quot;&gt; &amp; B/);
    page.pick(company("Sem empresa"));
    assert.equal(page.text("report", ["out"])[0], 1);
    page.pick(company(unusual.empresa));
    assert.equal(page.text("report", ["out"])[0], 2);
    page.pick("unassigned");
    assert.equal(page.text("report", ["out"])[0], 8);
});

test("a paginação do cliente Supabase entrega as 1.005 rotas ao filtro", async () => {
    const rows = Array.from({ length: 1005 }, (_, index) => {
        const id = String(index).padStart(4, "0");
        return { id, payload: route(id, "d1", "2026-11-04", index < 1000 ? "Alfa" : "Última página", 1, 0, 1) };
    });
    const ranges = [];
    const client = {
        from(table) {
            return {
                select() { return this; },
                eq() { return this; },
                async single() { return { data: { payload: seed.settings }, error: null }; },
                order(column, options) {
                    assert.equal(column, "id");
                    assert.equal(options.ascending, true);
                    return this;
                },
                range(from, to) {
                    if (table === "routes") ranges.push([from, to]);
                    return { data: (table === "routes" ? rows : []).slice(from, to + 1), error: null };
                }
            };
        }
    };
    const window = {
        LOGGICORE_CONFIG: { supabase: { url: "https://supabase.exemplo.test", anonKey: "chave-ficticia" } },
        supabase: { createClient: () => client }
    };
    vm.runInNewContext(read("supabase-client.js"), { window });
    const loaded = await window.rmsSupabase.loadState({ role: "admin" });
    assert.deepEqual(ranges, [[0, 999], [1000, 1999]]);
    assert.equal(new Set(loaded.routes.map((item) => item.id)).size, 1005);
    const page = pageHarness("weekly", { ...loaded, drivers: seed.drivers });
    page.pick(company("Última página"));
    assert.deepEqual(amounts(page, "week", weekFields), [5, 0, 5, 1]);
    page.pick("");
    assert.deepEqual(amounts(page, "week", weekFields), [1005, 0, 1005, 1]);
});

if (process.env.RMSLOGIS_BASELINE_APP) {
    test("os indicadores consolidados coincidem com a versão estável", () => {
        const baseline = readFileSync(process.env.RMSLOGIS_BASELINE_APP, "utf8");
        for (const [page, selectors] of [
            ["daily", [["report", dailyFields], ["performance", performanceFields]]],
            ["weekly", [["week", weekFields]]],
            ["fortnight", [["fortnight", fortnightFields]]]
        ]) {
            const current = pageHarness(page);
            const previous = pageHarness(page, seed, baseline);
            for (const [attribute, fields] of selectors) {
                assert.deepEqual(current.text(attribute, fields), previous.text(attribute, fields), page);
            }
        }
    });
}
