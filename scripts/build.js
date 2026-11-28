const { copyFileSync, mkdirSync, rmSync, writeFileSync } = require("node:fs");
const { dirname, join } = require("node:path");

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

function isPublicSupabaseKey(key) {
    if (/^sb_publishable_[A-Za-z0-9_-]+$/.test(key)) return true;
    if (!/^[\w-]+\.[\w-]+\.[\w-]+$/.test(key)) return false;

    // A leitura do JWT distingue a chave anon legada da service_role. O Supabase valida a assinatura.
    try {
        const payload = JSON.parse(Buffer.from(key.split(".")[1], "base64url").toString("utf8"));
        return payload?.role === "anon";
    } catch {
        return false;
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

function readConfiguration(env) {
    const variables = [
        "SUPABASE_URL", "SUPABASE_ANON_KEY", "CLIENT_ID", "CLIENT_NAME",
        "CLIENT_LOGO", "BRAND_PRIMARY", "BRAND_SECONDARY", "BRAND_ACCENT"
    ];
    const values = Object.fromEntries(variables.map((name) => [name, env[name]?.trim()]));
    const missing = variables.filter((name) => !values[name]);
    if (missing.length) throw new Error(`Variáveis obrigatórias ausentes: ${missing.join(", ")}.`);

    const url = validateUrl(values.SUPABASE_URL, "SUPABASE_URL", true);
    if (!isPublicSupabaseKey(values.SUPABASE_ANON_KEY)) {
        throw new Error("SUPABASE_ANON_KEY deve conter uma chave publishable ou um JWT com papel anon.");
    }
    if (!/^[a-z0-9]+(?:-[a-z0-9]+)*$/.test(values.CLIENT_ID)) {
        throw new Error("CLIENT_ID deve usar letras minúsculas, números e hífens entre segmentos.");
    }
    for (const name of ["BRAND_PRIMARY", "BRAND_SECONDARY", "BRAND_ACCENT"]) {
        if (!/^#[0-9a-f]{6}$/i.test(values[name])) throw new Error(`${name} deve usar o formato #RRGGBB.`);
    }
    const logo = values.CLIENT_LOGO === "rms-logo.svg"
        ? values.CLIENT_LOGO
        : validateUrl(values.CLIENT_LOGO, "CLIENT_LOGO");

    return {
        supabase: { url, anonKey: values.SUPABASE_ANON_KEY },
        client: { id: values.CLIENT_ID, name: values.CLIENT_NAME, logo },
        brand: { primary: values.BRAND_PRIMARY, secondary: values.BRAND_SECONDARY, accent: values.BRAND_ACCENT }
    };
}

function build() {
    // O diretório gerado começa vazio, inclusive quando a configuração da próxima execução falha.
    rmSync(output, { recursive: true, force: true });

    // O arquivo local preenche apenas variáveis ausentes no ambiente do processo.
    try {
        process.loadEnvFile(join(root, ".env.local"));
    } catch (error) {
        if (error.code !== "ENOENT") throw error;
    }

    const config = readConfiguration(process.env);
    for (const file of publicFiles) {
        const destination = join(output, file);
        mkdirSync(dirname(destination), { recursive: true });
        copyFileSync(join(root, file), destination);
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
