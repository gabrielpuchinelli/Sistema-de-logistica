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
        document.title = document.title.replace(/^LoggiCore \| /, () => `${client.name} | `);

        const loginBrand = document.querySelector(".login-brand");
        if (loginBrand) {
            const loginLogo = document.createElement("img");
            loginLogo.className = "brand-logo";
            loginLogo.src = client.logo;
            loginLogo.alt = `Logo ${client.name}`;
            loginBrand.prepend(loginLogo);
            setText(".login-brand-copy h1", client.loginTitle);
        }
    }

    return {
        applyBrand,
        setText,
        renderEmpty
    };
})();
