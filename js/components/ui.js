window.RMSUI = (() => {
    function setText(selector, value) {
        document.querySelectorAll(selector).forEach((element) => {
            element.textContent = value;
        });
    }

    function renderEmpty(tbody, columns, message) {
        tbody.innerHTML = `<tr><td class="empty-row" colspan="${columns}">${message}</td></tr>`;
    }

    function applyBrand() {
        const config = window.LOGGICORE_CONFIG;
        if (!config) return;

        const { client, brand } = config;
        const rootStyle = document.documentElement.style;
        rootStyle.setProperty("--azul", brand.primary);
        rootStyle.setProperty("--menu", brand.secondary);
        rootStyle.setProperty("--amarelo", brand.accent);
        if (brand.background) {
            rootStyle.setProperty("--fundo", brand.background);
            document.documentElement.dataset.brandTheme = "custom";
        }
        if (brand.font === "Inter") {
            rootStyle.setProperty("--fonte", "Inter, system-ui, sans-serif");
        }
        if (client.favicon) {
            const favicon = document.createElement("link");
            favicon.rel = "icon";
            favicon.href = client.favicon;
            document.head.append(favicon);
        }
        document.title = document.title.replace(/^LoggiCore \| /, () => `${client.name} | `);

        const loginBrand = document.querySelector(".login-brand");
        if (loginBrand) {
            const loginLogo = document.createElement("img");
            loginLogo.className = "brand-logo";
            loginLogo.src = client.logo;
            loginLogo.alt = `Logo ${client.name}`;
            loginBrand.prepend(loginLogo);
            setText(".login-brand-copy h1", client.loginTitle);
            if (client.subtitle) setText(".login-brand-copy span", client.subtitle);
            if (client.logo === "assets/brand/loggicore/logo.png"
                && client.loginTitle === "LoggiCore" && client.subtitle === "Sistema de Gestão Logística") {
                // O texto já aparece na imagem oficial. O título e subtítulo ficam disponíveis para leitores de tela.
                loginBrand.classList.add("login-brand-with-wordmark");
                loginLogo.alt = "";
            }
        }

        if (client.headerLogo) {
            const topbar = document.querySelector(".topbar");
            if (topbar) {
                const headerLogo = document.createElement("img");
                headerLogo.className = "topbar-brand";
                headerLogo.src = client.headerLogo;
                headerLogo.alt = client.name;
                topbar.prepend(headerLogo);
            }
        }
    }

    return {
        applyBrand,
        setText,
        renderEmpty
    };
})();
