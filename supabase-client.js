(function () {
    const config = window.LOGGICORE_CONFIG?.supabase;
    const configured = Boolean(config?.url && config?.anonKey);
    const client = configured
        ? window.supabase.createClient(config.url, config.anonKey)
        : null;
    const tables = {
        drivers: "drivers",
        routes: "routes",
        entradasGalpao: "warehouse_entries",
        recebimentos: "receipts"
    };
    const DOCS_BUCKET = "driver-docs";
    const EMPLOYEE_DOCS_BUCKET = "employee-docs";
    let settingsSnapshot = null;
    const recordSnapshots = {};
    const privateDriverSnapshots = new Map();
    let writeQueue = Promise.resolve();

    function publicDriver(record) {
        const { cpf, cnh, endereco, email, pixTipo, pixChave, docIdentidade, docResidencia, ...publicData } = record;
        return publicData;
    }

    async function getProfile() {
        const { data: { user }, error: authError } = await client.auth.getUser();
        if (authError) throw authError;
        if (!user) return null;

        const { data: profile, error } = await client
            .from("profiles")
            .select("role")
            .eq("id", user.id)
            .single();
        if (error) throw error;
        return { user, role: profile.role };
    }

    async function loadAllRows(table, columns) {
        const pageSize = 1000;
        const rows = [];
        for (let from = 0; ; from += pageSize) {
            const { data, error } = await client.from(table)
                .select(columns)
                .order("id", { ascending: true })
                .range(from, from + pageSize - 1);
            if (error) throw error;
            rows.push(...(data || []));
            if (!data || data.length < pageSize) return rows;
        }
    }

    async function loadState(defaults) {
        const results = await Promise.all([
            ...Object.entries(tables).map(([key, table]) =>
                loadAllRows(table, "payload").then((rows) => {
                    return [key, rows.map((row) => row.payload)];
                })),
            client.from("app_settings").select("payload").eq("id", "system").single()
                .then(({ data, error }) => {
                    if (error) throw error;
                    return ["settings", data.payload];
                })
        ]);
        const loaded = Object.fromEntries(results);
        for (const key of Object.keys(tables)) {
            recordSnapshots[key] = new Map(
                loaded[key].map((record) => [record.id, JSON.stringify(key === "drivers" ? publicDriver(record) : record)])
            );
        }
        if (defaults.role === "admin") {
            const data = await loadAllRows("driver_private", "id, payload");
            const privateById = new Map(data.map((row) => [row.id, row.payload]));
            privateDriverSnapshots.clear();
            for (const [id, payload] of privateById) {
                privateDriverSnapshots.set(id, JSON.stringify(payload));
            }
            loaded.drivers = loaded.drivers.map((driver) => ({
                ...driver,
                ...(privateById.get(driver.id) || {})
            }));
        }
        loaded.funcionarios = [];
        if (defaults.role === "admin") {
            try {
                const data = await loadAllRows("employees", "payload");
                loaded.funcionarios = data.map((row) => row.payload);
            } catch (error) {
                console.error("Falha ao carregar funcionarios:", error);
            }
        }
        recordSnapshots.funcionarios = new Map(
            loaded.funcionarios.map((record) => [record.id, JSON.stringify(record)])
        );
        settingsSnapshot = JSON.stringify(loaded.settings);
        return { ...defaults, ...loaded };
    }

    function saveState(state, role) {
        writeQueue = writeQueue.catch(() => {}).then(async () => {
            for (const [key, table] of Object.entries(tables)) {
                if (role === "operador" && ["routes", "entradasGalpao"].includes(key)) continue;
                const records = state[key] || [];
                const rows = records
                    .map((record) => ({
                        id: record.id,
                        payload: key === "drivers" ? publicDriver(record) : record,
                        ...(key === "entradasGalpao" ? { route_id: record.routeId || null } : {})
                    }))
                    .filter((row) => recordSnapshots[key].get(row.id) !== JSON.stringify(row.payload));
                if (rows.length) {
                    const { error } = await client.from(table).upsert(rows, { onConflict: "id" });
                    if (error) throw error;
                    for (const row of rows) recordSnapshots[key].set(row.id, JSON.stringify(row.payload));
                }
                if (key === "drivers" && role === "admin" && records.length) {
                    const privateRows = records.map((record) => ({
                        id: record.id,
                        payload: {
                            cpf: record.cpf || "",
                            cnh: record.cnh || "",
                            endereco: record.endereco || "",
                            email: record.email || "",
                            pixTipo: record.pixTipo || "",
                            pixChave: record.pixChave || "",
                            docIdentidade: record.docIdentidade || "",
                            docResidencia: record.docResidencia || ""
                        }
                    })).filter((row) => privateDriverSnapshots.get(row.id) !== JSON.stringify(row.payload));
                    if (privateRows.length) {
                        const { error } = await client.from("driver_private").upsert(privateRows, { onConflict: "id" });
                        if (error) throw error;
                        for (const row of privateRows) privateDriverSnapshots.set(row.id, JSON.stringify(row.payload));
                    }
                }
            }

            if (role === "admin") {
                const employeeRows = (state.funcionarios || [])
                    .map((record) => ({ id: record.id, payload: record }))
                    .filter((row) => recordSnapshots.funcionarios.get(row.id) !== JSON.stringify(row.payload));
                if (employeeRows.length) {
                    await persistEmployees(employeeRows);
                }
            }

            const nextSettings = JSON.stringify(state.settings);
            if (role === "admin" && nextSettings !== settingsSnapshot) {
                const { error } = await client.from("app_settings").upsert(
                    { id: "system", payload: state.settings },
                    { onConflict: "id" }
                );
                if (error) throw error;
                settingsSnapshot = nextSettings;
            }
        });
        return writeQueue;
    }

    async function persistEmployees(rows, change) {
        const employees = client.from("employees");
        let query;
        if (!change) {
            query = employees.upsert(rows, { onConflict: "id" });
        } else if (!change.previous) {
            query = employees.insert(rows);
        } else {
            const [row] = rows;
            query = employees.update({ payload: row.payload }).eq("id", row.id);
            // Protege anexos, remuneração e situação do funcionário em edições desatualizadas.
            for (const [field, value] of Object.entries(change.previous)) {
                const column = `payload->>${field}`;
                query = value == null ? query.is(column, null) : query.eq(column, value);
            }
        }
        const { data, error } = await (change ? query.select("id").maybeSingle() : query);
        if (error) throw error;
        if (change && !data) return false;
        for (const row of rows) recordSnapshots.funcionarios.set(row.id, JSON.stringify(row.payload));
        return true;
    }

    function saveEmployee(record, previous, role) {
        if (role !== "admin") return Promise.reject(new Error("Acesso administrativo necessário."));
        const previousFields = previous && {
            docIdentidade: previous.docIdentidade,
            docResidencia: previous.docResidencia,
            docMei: previous.docMei,
            remuneracao: previous.remuneracao,
            remuneracaoAnterior: previous.remuneracaoAnterior,
            dataReajuste: previous.dataReajuste,
            admissao: previous.admissao,
            status: previous.status,
            dataDesligamento: previous.dataDesligamento
        };
        writeQueue = writeQueue.catch(() => {}).then(() =>
            persistEmployees([{ id: record.id, payload: record }], { previous: previousFields }));
        return writeQueue;
    }

    async function createRoute(route) {
        const { data, error } = await client.rpc("create_route", { p_route: route });
        if (error) throw error;
        recordSnapshots.routes.set(data.id, JSON.stringify(data));
        return data;
    }

    async function closeRoute(routeId, returned, discount) {
        const { data, error } = await client.rpc("close_route", {
            p_route_id: routeId,
            p_returned: returned,
            p_discount: discount
        });
        if (error) throw error;
        recordSnapshots.routes.set(data.route.id, JSON.stringify(data.route));
        if (data.warehouse_entry) {
            recordSnapshots.entradasGalpao.set(
                data.warehouse_entry.id,
                JSON.stringify(data.warehouse_entry)
            );
        }
        return data;
    }

    async function updateWarehouseEntry(entryId, changes) {
        const { data, error } = await client.rpc("update_warehouse_entry", {
            p_entry_id: entryId,
            p_changes: changes
        });
        if (error) throw error;
        recordSnapshots.entradasGalpao.set(data.entry.id, JSON.stringify(data.entry));
        return data.entry;
    }

    async function deleteWarehouseEntry(entryId) {
        const { error } = await client.rpc("delete_warehouse_entry", { p_entry_id: entryId });
        if (error) throw error;
        recordSnapshots.entradasGalpao.delete(entryId);
    }

    async function updateRoute(routeId, changes) {
        const { data, error } = await client.rpc("update_route", {
            p_route_id: routeId,
            p_changes: changes
        });
        if (error) throw error;
        recordSnapshots.routes.set(data.route.id, JSON.stringify(data.route));
        if (data.removed_entry_id) recordSnapshots.entradasGalpao.delete(data.removed_entry_id);
        if (data.warehouse_entry) {
            recordSnapshots.entradasGalpao.set(data.warehouse_entry.id, JSON.stringify(data.warehouse_entry));
        }
        return data;
    }

    async function deleteRoute(routeId) {
        const { error } = await client.from(tables.routes).delete().eq("id", routeId);
        if (error) throw error;
        recordSnapshots.routes.delete(routeId);
    }

    async function registerDriver(record) {
        const publicData = publicDriver(record);
        const { data, error } = await client.rpc("register_driver", {
            p_driver: publicData,
            p_private: {
                cpf: record.cpf || "",
                cnh: record.cnh || "",
                endereco: record.endereco || "",
                email: record.email || "",
                pixTipo: record.pixTipo || "",
                pixChave: record.pixChave || "",
                docIdentidade: record.docIdentidade || "",
                docResidencia: record.docResidencia || ""
            }
        });
        if (error) throw error;
        recordSnapshots.drivers.set(data.id, JSON.stringify(data));
        return data;
    }

    async function getDriverDetails(driverId) {
        const { data, error } = await client.rpc("get_driver_details", { p_driver_id: driverId });
        if (error) throw error;
        return data;
    }

    async function updateDriver(record) {
        const { data, error } = await client.rpc("update_driver", { p_driver: record });
        if (error) throw error;
        recordSnapshots.drivers.set(data.id, JSON.stringify(publicDriver(data)));
        return data;
    }

    async function uploadDriverDocument(driverId, kind, prepared) {
        const path = `${driverId}/${kind}-${Date.now()}.${prepared.ext}`;
        const { error } = await client.storage
            .from(DOCS_BUCKET)
            .upload(path, prepared.blob, { contentType: prepared.type, upsert: false });
        if (error) throw error;
        return path;
    }

    async function getDriverDocumentUrl(path) {
        const { data, error } = await client.storage.from(DOCS_BUCKET).createSignedUrl(path, 60);
        if (error) throw error;
        return data.signedUrl;
    }

    async function removeDriverDocuments(paths) {
        const list = paths.filter(Boolean);
        if (!list.length) return;
        const { error } = await client.storage.from(DOCS_BUCKET).remove(list);
        if (error) throw error;
    }

    async function uploadEmployeeDocument(employeeId, kind, prepared) {
        const path = `${employeeId}/${kind}/${crypto.randomUUID()}.${prepared.ext}`;
        const { error } = await client.storage.from(EMPLOYEE_DOCS_BUCKET)
            .upload(path, prepared.blob, { contentType: prepared.type, upsert: false });
        if (error) throw error;
        return path;
    }

    async function getEmployeeDocumentUrl(path) {
        const { data, error } = await client.storage.from(EMPLOYEE_DOCS_BUCKET).createSignedUrl(path, 60);
        if (error) throw error;
        return data.signedUrl;
    }

    async function removeEmployeeDocuments(paths) {
        const { error } = await client.storage.from(EMPLOYEE_DOCS_BUCKET).remove(paths);
        if (error) throw error;
    }

    async function registerWarehouseEntry(entry) {
        const { data, error } = await client.rpc("register_warehouse_entry", { p_entry: entry });
        if (error) throw error;
        recordSnapshots.entradasGalpao.set(data.id, JSON.stringify(data));
        return data;
    }

    async function listSackArrivals(day, company) {
        const rows = [];
        for (let from = 0; ; from += 1000) {
            const { data, error } = await client.from("warehouse_sack_arrivals")
                .select("id,sacas,chegada_em,conferida_em").eq("dia", day).eq("empresa", company)
                .order("chegada_em").order("id").range(from, from + 999);
            if (error) throw error;
            rows.push(...data);
            if (data.length < 1000) return rows;
        }
    }

    async function saveSackArrival(params) {
        const { error } = await client.rpc("save_sack_arrival", params);
        if (error) throw error;
    }

    async function confirmSackArrivals(params) {
        const { data, error } = await client.rpc("confirm_sack_arrivals", params);
        if (error) throw error;
        recordSnapshots.entradasGalpao.set(data.id, JSON.stringify(data));
        return data;
    }

    async function clearBusinessData() {
        const businessTables = Object.values(tables);
        if (window.LOGGICORE_CONFIG?.client?.id === "cliente02") businessTables.push("warehouse_sack_arrivals");
        for (const table of businessTables) {
            const { error } = await client.from(table).delete().not("id", "is", null);
            if (error) throw error;
        }
    }

    window.rmsSupabase = {
        configured,
        getSession: () => client.auth.getSession(),
        getProfile,
        signIn: (email, password) => client.auth.signInWithPassword({ email, password }),
        signOut: () => client.auth.signOut(),
        loadState,
        saveState,
        saveEmployee,
        createRoute,
        closeRoute,
        updateRoute,
        deleteRoute,
        updateWarehouseEntry,
        deleteWarehouseEntry,
        registerDriver,
        getDriverDetails,
        updateDriver,
        uploadDriverDocument,
        getDriverDocumentUrl,
        removeDriverDocuments,
        uploadEmployeeDocument,
        getEmployeeDocumentUrl,
        removeEmployeeDocuments,
        registerWarehouseEntry,
        listSackArrivals,
        saveSackArrival,
        confirmSackArrivals,
        clearBusinessData
    };
})();
