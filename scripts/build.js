const { copyFileSync, mkdirSync, readFileSync, rmSync, writeFileSync } = require("node:fs");
const { dirname, join } = require("node:path");
const { parseEnv } = require("node:util");

const root = join(__dirname, "..");
const output = join(root, "dist");

// A lista explícita mantém documentação, migrations e arquivos locais fora da publicação.
const publicFiles = [
    "index.html",
    "dashboard.html",
    "entregadores.html",
    "nova_Saida.html",
    "fechamento.html",
    "historico.html",
    "relatorio_Diario.html",
    "fechamento_Semanal.html",
    "fechamento_Quinzenal.html",
    "pagamentos.html",
    "funcionarios.html",
    "configuracoes.html",
    "style.css",
    "rms-logo.svg",
    "supabase-client.js",
    "js/utils/format.js",
    "js/components/ui.js",
    "app.js"
];

const requiredVariables = [
    "SUPABASE_URL", "SUPABASE_ANON_KEY", "CLIENT_ID", "CLIENT_NAME",
    "CLIENT_LOGO", "BRAND_PRIMARY", "BRAND_SECONDARY", "BRAND_ACCENT",
    "EXPECTED_CLIENT_ID", "EXPECTED_SUPABASE_URL"
];

function validateSupabaseKey(key, url) {
    if (/^sb_publishable_[A-Za-z0-9_-]+$/.test(key)) return;

    let payload;
    try {
        const [header, claims, signature, extra] = key.split(".");
        const decode = (part) => JSON.parse(Buffer.from(part, "base64url").toString("utf8"));
        if (extra !== undefined || !/^[\w-]+$/.test(header || "") || !/^[\w-]+$/.test(claims || "")
            || !/^[\w-]{43}$/.test(signature || "") || decode(header)?.alg !== "HS256") throw new Error();
        payload = decode(claims);
    } catch {
        // A mensagem abaixo é a mesma para formato inválido e chave privada.
    }
    if (payload?.role !== "anon") {
        throw new Error("SUPABASE_ANON_KEY deve conter uma chave publishable ou um JWT com papel anon.");
    }

    // Só o Supabase valida a assinatura. A referência do JWT legado detecta trocas de projeto hospedado.
    const hostedProject = new URL(url).hostname.match(/^([a-z0-9]+)\.supabase\.co\.?$/);
    if (hostedProject && payload.ref !== hostedProject[1]) {
        throw new Error("SUPABASE_ANON_KEY tem referência de projeto diferente de SUPABASE_URL.");
    }
}

function validateUrl(value, variable, allowLocalHttp = false) {
    let url;
    try {
        url = new URL(value);
    } catch {
        throw new Error(`${variable} deve ser uma URL absoluta válida.`);
    }

    const localHttp = allowLocalHttp && url.protocol === "http:"
        && ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
    if ((url.protocol !== "https:" && !localHttp) || url.username || url.password || url.search || url.hash) {
        throw new Error(`${variable} deve usar HTTPS e estar livre de credenciais, parâmetros e fragmentos.`
            + (allowLocalHttp ? " Para testes locais, HTTP é aceito em loopback." : ""));
    }
    return url.href;
}

const bundledImages = new Set([
    "rms-logo.svg",
    "assets/brand/loggicore/logo.png",
    "assets/brand/loggicore/logo-horizontal.png",
    "assets/brand/loggicore/favicon.png",
    "assets/brand/caslu-log/logo.jpg"
]);
const brandOptions = [
    "LOGIN_BRAND_TITLE", "CLIENT_SUBTITLE", "CLIENT_HEADER_LOGO",
    "CLIENT_FAVICON", "BRAND_BACKGROUND", "BRAND_FONT", "BRAND_LAYOUT"
];
const interFiles = ["assets/fonts/InterVariable.woff2", "assets/fonts/Inter-OFL.txt"];

function imageSource(value, variable) {
    return bundledImages.has(value) ? value : validateUrl(value, variable);
}

function readConfiguration(env) {
    const values = Object.fromEntries(requiredVariables.map((name) => [name, env[name]?.trim()]));
    const missing = requiredVariables.filter((name) => !values[name]);
    if (missing.length) throw new Error(`Variáveis obrigatórias ausentes: ${missing.join(", ")}.`);

    const url = validateUrl(values.SUPABASE_URL, "SUPABASE_URL", true);
    if (url !== validateUrl(values.EXPECTED_SUPABASE_URL, "EXPECTED_SUPABASE_URL", true)) {
        throw new Error("SUPABASE_URL difere de EXPECTED_SUPABASE_URL.");
    }
    validateSupabaseKey(values.SUPABASE_ANON_KEY, url);
    if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(values.CLIENT_ID)) {
        throw new Error("CLIENT_ID deve usar letras minúsculas, números e hífens entre segmentos.");
    }
    if (values.CLIENT_ID !== values.EXPECTED_CLIENT_ID) {
        throw new Error("CLIENT_ID difere de EXPECTED_CLIENT_ID.");
    }
    const background = env.BRAND_BACKGROUND?.trim();
    const font = env.BRAND_FONT?.trim();
    const layout = env.BRAND_LAYOUT?.trim();
    for (const [name, color] of Object.entries({
        BRAND_PRIMARY: values.BRAND_PRIMARY, BRAND_SECONDARY: values.BRAND_SECONDARY,
        BRAND_ACCENT: values.BRAND_ACCENT, ...(background && { BRAND_BACKGROUND: background })
    })) {
        if (!/^#[0-9a-f]{6}$/i.test(color)) throw new Error(`${name} deve usar o formato #RRGGBB.`);
    }
    if (font && font !== "Inter") throw new Error("BRAND_FONT deve ser Inter ou ficar em branco.");
    if (layout && !["stacked", "split"].includes(layout)) throw new Error("BRAND_LAYOUT deve ser stacked, split ou ficar em branco.");

    const logo = imageSource(values.CLIENT_LOGO, "CLIENT_LOGO");
    const headerLogo = env.CLIENT_HEADER_LOGO?.trim();
    const favicon = env.CLIENT_FAVICON?.trim();
    const subtitle = env.CLIENT_SUBTITLE?.trim();

    return {
        supabase: { url, anonKey: values.SUPABASE_ANON_KEY },
        client: {
            id: values.CLIENT_ID,
            name: values.CLIENT_NAME,
            logo,
            loginTitle: env.LOGIN_BRAND_TITLE?.trim() || values.CLIENT_NAME,
            subtitle,
            headerLogo: headerLogo ? imageSource(headerLogo, "CLIENT_HEADER_LOGO") : undefined,
            favicon: favicon ? imageSource(favicon, "CLIENT_FAVICON") : undefined
        },
        brand: {
            primary: values.BRAND_PRIMARY, secondary: values.BRAND_SECONDARY, accent: values.BRAND_ACCENT,
            background, font, layout
        }
    };
}

function configurationEnvironment(env) {
    // Uma fonte por build evita completar uma configuração parcial com dados de outra unidade.
    if (env.VERCEL === "1" || env.CF_PAGES === "1"
        || [...requiredVariables, ...brandOptions].some((name) => Object.hasOwn(env, name))) {
        return env;
    }
    try {
        return parseEnv(readFileSync(join(root, ".env.local"), "utf8"));
    } catch (error) {
        if (error.code !== "ENOENT") throw error;
        return env;
    }
}

function escapeHtml(value) {
    return value.replace(/[&<>"']/g, (character) => ({
        "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
    }[character]));
}

function renderPageBrand(template, { client, brand }) {
    const title = escapeHtml(client.name);
    const colors = [
        `--azul: ${brand.primary}`,
        `--menu: ${brand.secondary}`,
        `--amarelo: ${brand.accent}`
    ];
    if (brand.background) colors.push(`--fundo: ${brand.background}`);
    if (brand.font === "Inter") colors.push("--fonte: Inter, system-ui, sans-serif");
    const head = [
        `<style>:root { ${colors.join("; ")}; }</style>`
    ];
    if (client.favicon) head.push(`<link rel="icon" href="${escapeHtml(client.favicon)}">`);
    if (brand.font === "Inter") {
        head.push('<link rel="preload" href="assets/fonts/InterVariable.woff2" as="font" type="font/woff2" crossorigin>');
    }

    let html = template.replace("</head>", () => `    ${head.join("\n    ")}\n</head>`)
        .replace("<title>LoggiCore | ", () => `<title>${title} | `);
    if (client.id === "cliente02") {
        html = html.replace('class="form-panel dashboard-entry"', 'class="form-panel dashboard-entry" data-edit-only hidden')
            .replace('Registrar entrada de pacotes na dashboard', 'Conferir sacas no Dashboard')
            .replace('href="dashboard.html" hidden>Conferir sacas', 'href="dashboard.html#recebimento-sacas" hidden>Conferir sacas');
    }
    const stacked = brand.layout === "stacked";
    const themeAttribute = brand.background ? ' data-brand-theme="custom"' : "";
    const layoutAttribute = brand.layout ? ` data-brand-layout="${brand.layout}"` : "";
    html = html.replace('<html lang="pt-br">', `<html lang="pt-br"${themeAttribute}${layoutAttribute}>`);

    if (html.includes('class="login-brand"')) {
        const isOfficialWordmark = client.logo === "assets/brand/loggicore/logo.png"
            && client.loginTitle === "LoggiCore" && client.subtitle === "Sistema de Gestão Logística";
        // A arte oficial já contém o título e o subtítulo. A cópia textual segue disponível para leitores de tela.
        const className = stacked || isOfficialWordmark ? "login-brand login-brand-with-wordmark" : "login-brand";
        const alt = isOfficialWordmark ? "" : `Logo ${title}`;
        const dimensions = {
            "assets/brand/loggicore/logo.png": ' width="950" height="738"',
            "assets/brand/caslu-log/logo.jpg": ' width="1254" height="1254"'
        }[client.logo] || "";
        html = html.replace('<section class="login-brand">', () => (
            `<section class="${className}">\n            <img class="brand-logo" src="${escapeHtml(client.logo)}" alt="${alt}"${dimensions}>`
        )).replace("<h1>LoggiCore</h1>", () => `<h1>${escapeHtml(client.loginTitle)}</h1>`);
        if (client.subtitle) {
            html = html.replace("<span>Plataforma de Gestão Logística</span>", () => `<span>${escapeHtml(client.subtitle)}</span>`);
        }
        if (stacked) {
            html = html.replace("</form>", '</form>\n        <footer class="platform-credit">LoggiCore</footer>');
        }
    } else if (stacked) {
        html = html.replace('<a class="logo" href="dashboard.html">LoggiCore</a>', () => (
            `<a class="logo logo-text" href="dashboard.html"><strong>${title}</strong><span>LoggiCore</span></a>`
        ));
    } else {
        const headerLogo = client.headerLogo || client.logo;
        const dimensions = headerLogo === "assets/brand/loggicore/logo-horizontal.png" ? ' width="1200" height="292"' : "";
        const image = `src="${escapeHtml(headerLogo)}" alt="${title}"${dimensions}`;
        html = html.replace('<a class="logo" href="dashboard.html">LoggiCore</a>', () => (
            `<a class="logo" href="dashboard.html"><img ${image}></a>`
        ));
        if (client.headerLogo) {
            html = html.replace('<header class="topbar">', () => (
                `<header class="topbar">\n            <img class="topbar-brand" ${image}>`
            ));
        }
    }
    return html;
}

function build() {
    // O diretório gerado começa vazio, inclusive quando a configuração da próxima execução falha.
    rmSync(output, { recursive: true, force: true });

    const config = readConfiguration(configurationEnvironment(process.env));
    const brandFiles = [config.client.logo, config.client.headerLogo, config.client.favicon]
        .filter((file) => bundledImages.has(file));
    if (config.brand.font === "Inter") brandFiles.push(...interFiles);
    for (const file of new Set([...publicFiles, ...brandFiles])) {
        const destination = join(output, file);
        mkdirSync(dirname(destination), { recursive: true });
        const source = join(root, file);
        if (file.endsWith(".html")) {
            writeFileSync(destination, renderPageBrand(readFileSync(source, "utf8"), config));
        } else {
            copyFileSync(source, destination);
        }
    }
    writeFileSync(join(output, "supabase-config.js"),
        `window.LOGGICORE_CONFIG = ${JSON.stringify(config, null, 4)};\n`);
    console.log("Build concluído em dist/.");
}

try {
    build();
} catch (error) {
    console.error(`Falha no build: ${error.message}`);
    process.exitCode = 1;
}
