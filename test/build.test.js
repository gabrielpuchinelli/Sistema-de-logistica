const assert = require("node:assert/strict");
const { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } = require("node:fs");
const { tmpdir } = require("node:os");
const { dirname, join } = require("node:path");
const { spawnSync } = require("node:child_process");
const { runInNewContext } = require("node:vm");
const { test } = require("node:test");

const root = join(__dirname, "..");
const publicFiles = [
    "index.html", "dashboard.html", "entregadores.html", "nova_Saida.html",
    "fechamento.html", "historico.html", "relatorio_Diario.html", "fechamento_Semanal.html",
    "fechamento_Quinzenal.html", "pagamentos.html", "funcionarios.html", "configuracoes.html",
    "style.css", "rms-logo.svg", "supabase-client.js", "js/utils/format.js",
    "js/components/ui.js", "app.js"
];

function configuration(id) {
    return {
        SUPABASE_URL: `https://${id}.supabase.co`,
        EXPECTED_SUPABASE_URL: `https://${id}.supabase.co/`,
        SUPABASE_ANON_KEY: `sb_publishable_chave_ficticia_${id}`,
        CLIENT_ID: id,
        EXPECTED_CLIENT_ID: id,
        CLIENT_NAME: `Unidade ${id}`,
        CLIENT_LOGO: `https://marca-exemplo.invalid/${id}.svg`,
        BRAND_PRIMARY: "#155E75",
        BRAND_SECONDARY: "#164E63",
        BRAND_ACCENT: "#F59E0B"
    };
}

function fixture(t) {
    const directory = mkdtempSync(join(tmpdir(), "loggicore-build-"));
    t.after(() => rmSync(directory, { recursive: true, force: true }));
    for (const file of [...publicFiles, "scripts/build.js"]) {
        const target = join(directory, file);
        mkdirSync(dirname(target), { recursive: true });
        copyFileSync(join(root, file), target);
    }
    return directory;
}

function build(directory, env) {
    const result = spawnSync(process.execPath, ["scripts/build.js"], {
        cwd: directory,
        env,
        encoding: "utf8"
    });
    assert.ifError(result.error);
    return result;
}

function artifact(directory) {
    const window = {};
    runInNewContext(readFileSync(join(directory, "dist", "supabase-config.js"), "utf8"), { window });
    return window.LOGGICORE_CONFIG;
}

function writeLocalEnv(directory, env) {
    const lines = Object.entries(env).map(([key, value]) => `${key}=${JSON.stringify(value)}`);
    writeFileSync(join(directory, ".env.local"), lines.join("\n"));
}

function legacyKey(ref, role = "anon", alg = "HS256") {
    const encode = (object) => Buffer.from(JSON.stringify(object)).toString("base64url");
    return `${encode({ alg, typ: "JWT" })}.${encode({ ref, role })}.${Buffer.alloc(32).toString("base64url")}`;
}

test("publica apenas os arquivos previstos e serializa somente a configuração pública", (t) => {
    const directory = fixture(t);
    const env = configuration("unidadea");
    const privateFiles = [".env.example", ".env", "credentials.json", "docs/DEPLOY.md", "supabase/baseline.sql"];
    for (const file of privateFiles) {
        const target = join(directory, file);
        mkdirSync(dirname(target), { recursive: true });
        writeFileSync(target, "segredo-ficticio");
    }
    writeLocalEnv(directory, configuration("unidadeb"));
    const result = build(directory, { ...env, DATABASE_PASSWORD: "segredo-ficticio" });
    assert.equal(result.status, 0, result.stderr);

    const dist = join(directory, "dist");
    const files = readdirSync(dist, { recursive: true, withFileTypes: true })
        .filter((entry) => entry.isFile())
        .map((entry) => join(entry.parentPath, entry.name).slice(dist.length + 1).replaceAll("\\", "/"));
    assert.deepEqual(files.sort(), [...publicFiles, "supabase-config.js"].sort());
    const config = artifact(directory);
    assert.deepEqual(Object.keys(config).sort(), ["brand", "client", "supabase"]);
    assert.equal(config.client.id, env.CLIENT_ID);
    assert.equal(config.supabase.url, env.EXPECTED_SUPABASE_URL);
    assert.equal(config.supabase.anonKey, env.SUPABASE_ANON_KEY);
    assert.equal(config.client.loginTitle, env.CLIENT_NAME);
    assert.doesNotMatch(readFileSync(join(dist, "supabase-config.js"), "utf8"), /segredo-ficticio|EXPECTED_|unidadeb/);
    for (const name of publicFiles.filter((file) => file.endsWith(".html"))) {
        const page = readFileSync(join(dist, name), "utf8");
        assert.match(page, /<script src="supabase-config\.js"><\/script>/);
        assert.doesNotMatch(page, /RMSLogis|rms-logo\.svg/i);
    }
});

test("builds consecutivos usam somente o projeto e a marca selecionados", (t) => {
    const directory = fixture(t);
    for (const id of ["unidadea", "unidadeb"]) {
        const env = configuration(id);
        const result = build(directory, env);
        assert.equal(result.status, 0, result.stderr);
        const config = artifact(directory);
        assert.equal(config.client.id, id);
        assert.equal(config.client.name, env.CLIENT_NAME);
        assert.equal(config.client.logo, env.CLIENT_LOGO);
        assert.equal(config.supabase.url, env.EXPECTED_SUPABASE_URL);
        assert.equal(config.supabase.anonKey, env.SUPABASE_ANON_KEY);
    }
    assert.doesNotMatch(readFileSync(join(directory, "dist", "supabase-config.js"), "utf8"), /unidadea/);
});

test("lê configuração local completa e preserva o título de login configurado", (t) => {
    const directory = fixture(t);
    const env = { ...configuration("unidadea"), LOGIN_BRAND_TITLE: "Portal de Entregas", CLIENT_LOGO: "rms-logo.svg" };
    writeLocalEnv(directory, env);
    const result = build(directory, {});
    assert.equal(result.status, 0, result.stderr);

    const window = { LOGGICORE_CONFIG: artifact(directory) };
    const style = new Map();
    const heading = {};
    const loginBrand = { prepend(image) { this.image = image; } };
    const document = {
        title: "LoggiCore | Login",
        documentElement: { style: { setProperty: (name, value) => style.set(name, value) } },
        querySelector: (selector) => selector === ".login-brand" ? loginBrand : null,
        querySelectorAll: (selector) => selector === ".login-brand-copy h1" ? [heading] : [],
        createElement: (tagName) => ({ tagName })
    };
    runInNewContext(readFileSync(join(directory, "dist", "js/components/ui.js"), "utf8"), { window, document });
    window.RMSUI.applyBrand();
    assert.equal(document.title, `${env.CLIENT_NAME} | Login`);
    assert.equal(heading.textContent, env.LOGIN_BRAND_TITLE);
    assert.equal(loginBrand.image.className, "brand-logo");
    assert.equal(loginBrand.image.src, env.CLIENT_LOGO);
    assert.equal(style.get("--azul"), env.BRAND_PRIMARY);
    assert.equal(style.get("--menu"), env.BRAND_SECONDARY);
    assert.equal(style.get("--amarelo"), env.BRAND_ACCENT);
});

test("rejeita cada variável obrigatória ausente e remove a saída anterior", (t) => {
    const directory = fixture(t);
    const fullEnv = configuration("unidadea");
    assert.equal(build(directory, fullEnv).status, 0);
    for (const variable of Object.keys(fullEnv)) {
        const env = { ...fullEnv };
        delete env[variable];
        const result = build(directory, env);
        assert.equal(result.status, 1, variable);
        assert.ok(result.stderr.includes(`Variáveis obrigatórias ausentes: ${variable}.`), result.stderr);
        assert.equal(existsSync(join(directory, "dist")), false);
    }
});

test("configuração parcial e hospedagem não carregam outro cliente de .env.local", (t) => {
    const directory = fixture(t);
    writeLocalEnv(directory, configuration("outraunidade"));
    for (const env of [{ CLIENT_ID: "unidadea" }, { VERCEL: "1" }, { CF_PAGES: "1" }]) {
        const result = build(directory, env);
        assert.equal(result.status, 1);
        assert.match(result.stderr, /Variáveis obrigatórias ausentes/);
        assert.equal(existsSync(join(directory, "dist")), false);
    }
});

test("chaves privadas e chaves malformadas são rejeitadas sem registro do valor", (t) => {
    const directory = fixture(t);
    for (const key of ["sb_secret_ficticia", "sb_publishable_", "chave-invalida",
        legacyKey("unidadea", "service_role"), legacyKey("unidadea", "authenticated"),
        legacyKey("unidadea", "anon", "none")]) {
        const result = build(directory, { ...configuration("unidadea"), SUPABASE_ANON_KEY: key });
        assert.equal(result.status, 1);
        assert.match(result.stderr, /SUPABASE_ANON_KEY deve conter/);
        assert.ok(!result.stderr.includes(key));
        assert.equal(existsSync(join(directory, "dist")), false);
    }
});

test("confere a identidade prevista, a validade dos valores e a referência do JWT legado", (t) => {
    const directory = fixture(t);
    const env = configuration("unidadea");
    for (const [override, message] of [
        [{ CLIENT_ID: "unidadeb" }, /CLIENT_ID difere de EXPECTED_CLIENT_ID/],
        [{ CLIENT_ID: "Unidade A" }, /CLIENT_ID deve usar/],
        [{ SUPABASE_URL: "https://unidadeb.supabase.co" }, /SUPABASE_URL difere de EXPECTED_SUPABASE_URL/],
        [{ SUPABASE_URL: "https://usuario:senha@unidadea.supabase.co" }, /SUPABASE_URL deve usar HTTPS/],
        [{ BRAND_PRIMARY: "azul" }, /BRAND_PRIMARY deve usar/],
        [{ SUPABASE_ANON_KEY: legacyKey("unidadeb") }, /referência de projeto diferente/]
    ]) {
        const result = build(directory, { ...env, ...override });
        assert.equal(result.status, 1);
        assert.match(result.stderr, message);
        assert.doesNotMatch(result.stderr, /usuario:senha/);
        assert.equal(existsSync(join(directory, "dist")), false);
    }
    const result = build(directory, { ...env, SUPABASE_ANON_KEY: legacyKey("unidadea") });
    assert.equal(result.status, 0, result.stderr);
});

test("inclui somente os ativos locais da identidade selecionada", (t) => {
    const directory = fixture(t);
    const logo = "assets/brand/loggicore/logo.png";
    const header = "assets/brand/loggicore/logo-horizontal.png";
    const favicon = "assets/brand/loggicore/favicon.png";
    const brandFiles = [logo, header, favicon, "assets/fonts/InterVariable.woff2", "assets/fonts/Inter-OFL.txt"];
    for (const file of brandFiles) {
        const target = join(directory, file);
        mkdirSync(dirname(target), { recursive: true });
        copyFileSync(join(root, file), target);
    }

    const env = {
        ...configuration("cliente02"),
        CLIENT_NAME: "LoggiCore",
        CLIENT_SUBTITLE: "Sistema de Gestão Logística",
        CLIENT_LOGO: logo,
        CLIENT_HEADER_LOGO: header,
        CLIENT_FAVICON: favicon,
        BRAND_BACKGROUND: "#F1F5F9",
        BRAND_FONT: "Inter"
    };
    const result = build(directory, env);
    assert.equal(result.status, 0, result.stderr);
    const config = artifact(directory);
    assert.equal(config.client.subtitle, env.CLIENT_SUBTITLE);
    assert.equal(config.client.headerLogo, header);
    assert.equal(config.client.favicon, favicon);
    assert.equal(config.brand.background, env.BRAND_BACKGROUND);
    assert.equal(config.brand.font, env.BRAND_FONT);
    for (const file of brandFiles) assert.ok(existsSync(join(directory, "dist", file)), file);

    assert.equal(build(directory, { ...env, CLIENT_FAVICON: "../.env.local" }).status, 1);
    const next = build(directory, configuration("unidadeb"));
    assert.equal(next.status, 0, next.stderr);
    for (const file of brandFiles) assert.ok(!existsSync(join(directory, "dist", file)), file);
});
