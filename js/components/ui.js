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
        document.title = document.title.replace(/^RMSLogis \| /, () => `${client.name} | `);

        const loginLogo = document.querySelector(".login-brand .brand-logo");
        if (loginLogo) {
            loginLogo.setAttribute("src", client.logo);
            // A RMSLogis já exibe a marca do produto no título da tela de login.
            if (client.id !== "rmslogis" || client.name !== "RMSLogis") {
                loginLogo.alt = `Logo ${client.name}`;
                setText(".login-brand-copy h1", client.name);
            }
        }
    }

    return {
        applyBrand,
        setText,
        renderEmpty
    };
})();
