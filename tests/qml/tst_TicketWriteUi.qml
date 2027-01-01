import QtQuick
import QtTest
import TodoCpp

// Synthetic controller only. No account, clipboard or network is consulted.
TestCase {
    id: tc
    name: "TicketWriteUi"
    width: 760
    height: 480
    visible: true
    when: windowShown
    Item { id: host; anchors.fill: parent }
    Component {
        id: ticket
        TicketDialog {
            controller: QtObject {
                property string activeProfileId: "work"
                property var appSettings: ({integrations:{}})
                property var pausedFeatures: []
                    property var available: [
                        {key:"jira1", address:"jira/work", provider:"jira", name:"Jira", account:"Разработка", site:"https://issues.example.test", project:"PAY", write:true},
                        {key:"git2", address:"git/work", provider:"gitlab", name:"GitLab", account:"Сборка", site:"https://code.example.test", project:"work/api", write:false}
                    ]
                    property var drafts: ({})
                    property var sent: []
                    property string route: ""
                    property string peopleRequest: ""
                    signal activeProfileChanged()
                    signal mrRevisionChanged()
                    signal jiraFormPeopleFound(string request, var users, string error)
                    signal ticketActionFinished(string id, string source, var result, string error)
                    function trackerSettingsRequested(provider, row) { route = provider + "|" + row; }
                    function searchJiraFormPeople(id, address, project, issue, field, query, token) { peopleRequest = token; }
                    function ticketSources(id) { return available; }
                    function ticketDraft(id, source) { return drafts[source] || {}; }
                    function taskById(id) { return {id:id,title:"Исправить таймауты запроса при смене VPN"}; }
                    function saveTicketDraft(id, source, data) { drafts[source] = data; }
                    function ticketAction(id, source, action, data) { sent = sent.concat([{id, source, action, data}]); }
                    function jiraForm() {
                        return {stamp:"review-1", project:"PAY", type:"1", types:[{id:"1",label:"Задача"},{id:"2",label:"Подзадача",subtask:true}],
                            fields:[
                                {key:"team",label:"Команда",kind:"choice",required:true,options:[{id:"12",label:"Биллинг"},{id:"28",label:"Платформа"}]},
                                {key:"due",label:"Дата проверки",kind:"date",required:true,options:[]},
                                {key:"person",label:"Ревьюер",kind:"user",required:false,options:[]}
                            ]};
                    }
                    function reply() { ticketActionFinished("local","jira1",jiraForm(),""); }
            }
        }
    }

    function start() {
        const dialog = createTemporaryObject(ticket, host);
        dialog.start("local");
        tryCompare(dialog, "opened", true);
        return dialog;
    }
    function check(dialog) {
        dialog.request("form");
        compare(dialog.controller.sent[0].action, "form");
        compare(dialog.controller.sent[0].data.body, undefined);
        compare(dialog.controller.sent[0].data.title, undefined);
        dialog.controller.reply();
        const fields = findChild(dialog, "ticket-fields");
        fields.put("team", "12");
        fields.put("due", "2026-12-30");
        verify(dialog.ready);
        return fields;
    }

    function test_parent_context_requests_the_right_kind_and_never_touches_another_draft() {
        const dialog = createTemporaryObject(ticket, host);
        const api = dialog.controller;
        api.available = [api.available[1], Object.assign({}, api.available[0], {parent:"PAY-218"})];
        api.drafts = {jira1:{title:"Existing draft",project:"API"}};
        const context = {target:"jira1", key:"ROAD-15", project:"PAY", relation:"epic", summary:"Rollout"};
        dialog.start("local", context);
        tryCompare(dialog, "opened", true);
        compare(api.sent.length, 1);
        const target = api.sent[0].source;
        verify(target !== "jira1");
        compare(api.sent[0].data, {project:"PAY",type:"",relation:"epic",parent:"ROAD-15"});
        compare(api.sent[0].action, "form");
        api.ticketActionFinished("local",target,{stamp:"checked",project:"PAY",type:"1",types:[{id:"1",label:"Task"}],
            requiresParent:true,parent:"ROAD-15",parentTitle:"Rollout",epicField:"customfield_2",fields:[]},"");
        const title = findChild(dialog, "ticket-title");
        compare(title.text, "");
        verify(!findChild(dialog,"ticket-existing").visible);
        verify(!findChild(dialog,"ticket-parent").visible);
        title.text = "Publish package";
        verify(dialog.ready);
        dialog.ask();
        const confirm = findChild(dialog, "ticket-confirm");
        tryCompare(confirm, "opened", true);
        verify(confirm.fact.includes("ROAD-15") && confirm.fact.includes("Publish package"));
        keyClick(Qt.Key_Escape);
        tryCompare(confirm, "visible", false);
        compare(api.sent.length, 1);
        dialog.ask();
        tryCompare(confirm, "opened", true);
        findChild(confirm, "ticket-confirm-send").clicked();
        compare(api.sent.length, 2);
        compare(api.sent[1].source, target);
        compare(api.sent[1].action, "create");
        compare(api.sent[1].data.parent, "ROAD-15");
        compare(api.sent[1].data.epicField, "customfield_2");
        compare(api.drafts.jira1.title, "Existing draft");
        api.ticketActionFinished("local",target,{linked:"new",key:"PAY-333",title:"Publish package"},"");
        verify(findChild(dialog, "ticket-open").visible);
        dialog.close();
    }

    function test_field_defaults_are_opt_in_visible_in_preview_and_do_not_replace_draft_edits() {
        const dialog = start();
        const api = dialog.controller;
        dialog.request("form");
        const meta = Object.assign(api.jiraForm(), {description:true, formScope:"work-pay-task", preferences:{
            description:{kind:"textarea",value:"Reproduction",hidden:true},
            team:{kind:"choice",value:"12",hidden:true},
            person:{kind:"user",value:"u42",people:{".u42":"Robin"},hidden:true}
        }});
        api.ticketActionFinished("local","jira1",meta,"");
        const fields = findChild(dialog,"ticket-fields");
        compare(dialog.values.person,"u42");
        compare(dialog.values.team,"12");
        compare(fields.hidden.length,1);
        verify(!findChild(dialog,"ticket-body").visible);
        findChild(dialog,"ticket-reveal-description").clicked();
        compare(findChild(dialog,"ticket-body").text,"Reproduction");
        fields.put("due","2027-03-19");
        verify(dialog.ready);
        dialog.ask();
        const confirm = findChild(dialog,"ticket-confirm");
        tryCompare(confirm,"opened",true);
        verify(confirm.fact.includes("Reproduction") && confirm.fact.includes("Robin (u42)") && confirm.fact.includes("2027-03-19"));
        keyClick(Qt.Key_Escape);
        tryCompare(confirm,"visible",false);
        fields.put("person","");
        fields.put("team","28");
        findChild(dialog,"ticket-body").text = "";
        dialog.close();
        tryCompare(dialog,"visible",false);
        dialog.start("local");
        tryCompare(dialog,"opened",true);
        dialog.request("form");
        api.ticketActionFinished("local","jira1",meta,"");
        compare(dialog.values.team,"28");
        verify(!dialog.values.person);
        compare(findChild(dialog,"ticket-body").text,"");
        compare(api.sent.filter(s => s.action !== "form").length,0);
        dialog.close();
    }

    function test_colliding_options_and_removed_project_fields_are_not_replayed() {
        const dialog = start();
        const api = dialog.controller;
        dialog.request("form");
        const meta = Object.assign(api.jiraForm(), {formScope:"new", preferences:{
            team:{kind:"choice",value:"44",label:"Team"},
            due:{kind:"date",value:"2027-02-29",label:"Due date"},
            deleted:{kind:"string",value:"Internal",label:"Old field"},
            person:{kind:"user",schemaType:"obsolete",value:"a",hidden:true}
        }});
        api.ticketActionFinished("local","jira1",meta,"");
        verify(!!dialog.feedback && dialog.feedback.includes("Old field"));
        compare(Object.keys(dialog.values).length,0);
        verify(!dialog.ready);
        const fields = findChild(dialog,"ticket-fields");
        verify(!fields.hidden.length);
        fields.put("team","12");
        fields.put("due","2027-03-10");
        verify(dialog.ready);
        dialog.fieldOptions();
        const options = findChild(dialog,"jira-form-options");
        tryCompare(options,"opened",true);
        verify(!findChild(options.contentItem,"jira-show-due").enabled);
        findChild(options,"jira-options-reset").clicked();
        findChild(options,"jira-options-save").clicked();
        compare(api.sent[1].action,"defaults");
        compare(api.sent[1].data.formScope,"new");
        compare(api.sent[1].data.before.deleted.value,"Internal");
        compare(api.sent[1].data.after,{});
        api.ticketActionFinished("local","jira1",{},"Could not save");
        verify(options.visible && !options.saving && !!options.error);
        // Jira rejected the save. The edits still belong to this dialog.
        verify(options.dirty);
        const discard = findChild(options, "jira-options-discard");
        keyClick(Qt.Key_Escape);
        tryCompare(discard, "opened", true);
        verify(options.visible && options.dirty);
        keyClick(Qt.Key_Escape);
        tryCompare(discard, "visible", false);
        verify(options.visible && options.dirty && !!options.error);
        compare(options.entries, {});
        keyClick(Qt.Key_Escape);
        tryCompare(discard, "opened", true);
        findChild(discard, "jira-options-confirm-discard").clicked();
        tryCompare(options,"visible",false);
        compare(api.sent.length, 2);
        verify(!!dialog.preferences.deleted && dialog.visible && dialog.ready);
        dialog.close();
    }

    function test_jira_people_and_dates_choose_by_keyboard_without_sending() {
        const dialog = start();
        const api = dialog.controller;
        const fields = check(dialog);
        findChild(fields, "ticket-optional-fields").clicked();
        const query = findChild(fields,"ticket-query-person");
        query.forceActiveFocus(Qt.TabFocusReason);
        query.text = "same";
        tryVerify(() => !!api.peopleRequest);
        const first = api.peopleRequest;
        query.text = "another";
        api.jiraFormPeopleFound(first,[{name:"Other",id:"wrong"}],"");
        const users = findChild(fields,"ticket-users-person");
        verify(!users.visible && !dialog.ready);
        keyClick(Qt.Key_Return);
        tryVerify(() => first !== api.peopleRequest);
        api.jiraFormPeopleFound(api.peopleRequest,[{name:"Alex",id:"a"},{name:"Alex",id:"b"}],"");
        tryCompare(users,"count",2);
        keyClick(Qt.Key_Down);
        keyClick(Qt.Key_Return);
        compare(dialog.values.person,"b");
        verify(fields.summary().includes("Alex (b)") && dialog.ready);
        const due = findChild(fields,"ticket-field-due");
        due.forceActiveFocus(Qt.TabFocusReason);
        keyClick(Qt.Key_Down, Qt.AltModifier);
        const picker = findChild(fields,"ticket-field-calendar");
        tryCompare(picker,"opened",true);
        keyClick(Qt.Key_Right);
        keyClick(Qt.Key_Return);
        tryCompare(picker,"visible",false);
        compare(dialog.values.due,"2026-12-31");
        compare(api.sent.length,1);
        dialog.close();
    }

    function test_problem_opens_the_required_field_even_when_filtered_out() {
        const dialog = start();
        const api = dialog.controller;
        dialog.request("form");
        const meta = api.jiraForm();
        for (let i = 0; i < 32; ++i)
            meta.fields.push({key: "department_" + i, label: "Department " + i, kind: "string", required: false});
        api.ticketActionFinished("local", "jira1", meta, "");
        const fields = findChild(dialog, "ticket-fields");
        const jump = findChild(dialog, "ticket-focus-problem");
        const query = findChild(dialog, "ticket-fields-search");
        fields.put("team", "12");
        query.text = "Department 3";
        tryVerify(() => jump.visible && jump.enabled && fields.focusKey === "due");
        jump.activated();
        tryCompare(query, "text", "");
        tryVerify(() => {
            const due = findChild(fields, "ticket-field-due");
            return !!due && due.visible && due.activeFocus;
        });
        compare(dialog.values.team, "12");
        compare(api.sent.length, 1);
        verify(!dialog.ready);
        dialog.close();
    }

    function test_search_reaches_late_fields_and_preserves_a_hidden_entry() {
        const dialog = start();
        const api = dialog.controller;
        dialog.request("form");
        const meta = api.jiraForm();
        meta.formScope = "large";
        meta.fields = [];
        for (let i=0; i<80; ++i)
            meta.fields.push({key:"customfield_"+i,label:"Category "+i,kind:"string",required:false});
        meta.preferences = {customfield_79:{label:"Category 79",kind:"string",hidden:true,value:"Mobile"}};
        api.ticketActionFinished("local","jira1",meta,"");
        const fields = findChild(dialog,"ticket-fields");
        const search = findChild(dialog,"ticket-fields-search");
        search.text = "category 79";
        tryVerify(() => !!findChild(fields,"ticket-field-customfield_79"));
        const last = findChild(fields,"ticket-field-customfield_79");
        compare(last.text,"Mobile");
        fields.put("customfield_79","Desktop");
        search.text = "";
        tryCompare(last,"visible",false);
        verify(fields.summary().includes("Category 79 · Desktop"));
        dialog.fieldOptions();
        const options = findChild(dialog,"jira-form-options");
        tryCompare(options,"opened",true);
        findChild(options,"jira-options-search").text = "customfield_79";
        tryVerify(() => !!findChild(options.contentItem,"jira-remember-customfield_79"));
        findChild(options.contentItem,"jira-remember-customfield_79").clicked();
        compare(options.entries.customfield_79.value,"Desktop");
        verify(options.entries.customfield_79.hidden);
        options.close();
        dialog.close();
    }

    function test_picker_writes_a_timestamp_with_the_selected_day_and_offset() {
        const dialog = start();
        const api = dialog.controller;
        dialog.request("form");
        const meta = Object.assign(api.jiraForm(), {formScope:"with-time",fields:[
            {key:"when",label:"Target start",kind:"datetime",required:true}
        ]});
        api.ticketActionFinished("local","jira1",meta,"");
        const fields = findChild(dialog,"ticket-fields");
        const button = findChild(fields,"ticket-pick-when");
        button.clicked();
        const picker = findChild(fields,"ticket-field-calendar");
        tryCompare(picker,"opened",true);
        picker.hour = 14;
        picker.minute = 30;
        picker._pick(new Date(2027, 0, 12));
        tryCompare(picker,"visible",false);
        const selected = dialog.values.when;
        compare(new Date(selected).getTime(),new Date(2027,0,12,14,30).getTime());
        verify(fields.complete && dialog.ready, "The Jira payload needs a time zone in " + selected);
        dialog.close();
    }

    function test_switching_issue_types_drops_only_unchanged_templates() {
        const dialog = createTemporaryObject(ticket,host);
        const api = dialog.controller;
        api.available = [Object.assign({}, api.available[0], {parent:"PAY-218"})];
        dialog.start("local", {target:"jira1", key:"ROAD-15", project:"PAY", relation:"epic", summary:"Rollout"});
        tryCompare(dialog,"opened",true);
        const meta = Object.assign(api.jiraForm(), {description:true,formScope:"epic-task",parent:"ROAD-15",requiresParent:true,fields:[],
            preferences:{summary:{kind:"string",value:"Verify "},description:{kind:"textarea",value:"Test case"}}});
        api.ticketActionFinished("local",api.sent[0].source,meta,"");
        const title = findChild(dialog,"ticket-title");
        const body = findChild(dialog,"ticket-body");
        compare(title.text,"Verify ");
        compare(body.text,"Test case");
        body.text = "What I typed";
        dialog.change("2");
        compare(title.text,"");
        compare(body.text,"What I typed");
        compare(api.sent.length,2);
        compare(api.sent[1].action,"form");
        dialog.close();
    }

    function test_lookup_hides_private_draft_and_reopening_the_form_restores_it() {
        const dialog = start();
        const api = dialog.controller;
        const body = findChild(dialog, "ticket-body");
        body.text = "Body only for the new issue";
        const fields = check(dialog);
        compare(api.drafts.jira1.values.team, "12");
        dialog.switchMode(false);
        const project = findChild(dialog, "ticket-project");
        const key = findChild(dialog, "ticket-key");
        project.text = "OPS";
        project.textEdited();
        key.text = "OPS-188";
        dialog.request("lookup");
        compare(api.sent[1].data, {project:"OPS",lookup:"OPS-188"});
        api.ticketActionFinished("local","jira1",{},"Not found");
        dialog.switchMode(true);
        compare(project.text, "PAY");
        compare(body.text, "Body only for the new issue");
        verify(fields.summary().includes("Биллинг"));
        dialog.switchMode(false);
        compare(key.text, "OPS-188");
        compare(project.text, "OPS");
        dialog.selectSource(1);
        compare(body.text, "");
        verify(!dialog.canCreate);
        dialog.selectSource(0);
        compare(body.text, "Body only for the new issue");
        compare(dialog.values.due, "2026-12-30");
        verify(!dialog.ready);
        dialog.switchMode(false);
        compare(key.text, "OPS-188");
        dialog.close();
    }

    function test_long_project_does_not_change_its_target_when_the_draft_is_restored() {
        const dialog = createTemporaryObject(ticket, host);
        const api = dialog.controller;
        const project = "enterprise/".repeat(3000) + "wallet";
        api.drafts.git2 = {pending:true, project:project, title:"Fix", receipt:"23", body:"Git draft"};
        dialog.start("local");
        tryCompare(dialog, "opened", true);
        compare(dialog.projectKey.length, project.length);
        verify(dialog.projectKey.endsWith("/wallet"));
        const address = findChild(dialog, "ticket-recovery-address");
        tryVerify(() => address.visible && address.lineCount > 1 && !address.truncated);
        verify(address.text.startsWith(project) && address.text.endsWith("#23"));
        verify(!findChild(dialog, "ticket-project").visible && !findChild(dialog, "ticket-key").visible);
        findChild(dialog, "ticket-lookup").clicked();
        compare(api.sent.length, 1);
        compare(api.sent[0].action, "verify");
        compare(api.sent[0].data.project.length, project.length);
    }

    function test_project_and_type_changes_guard_the_previous_fields() {
        const dialog = start();
        check(dialog);
        const api = dialog.controller;
        const project = findChild(dialog, "ticket-project");
        const change = findChild(dialog, "ticket-change-form");
        const selector = findChild(dialog, "ticket-type");
        tryCompare(project, "readOnly", true);
        selector.currentIndex = 1;
        selector.activated(1);
        tryCompare(change, "opened", true);
        verify(change.fact.includes("Биллинг"));
        keyClick(Qt.Key_Escape);
        tryCompare(change, "visible", false);
        compare(selector.currentIndex, 0);
        compare(dialog.values.team, "12");
        findChild(dialog, "ticket-change-project").clicked();
        tryCompare(change, "opened", true);
        keyClick(Qt.Key_Return);
        tryCompare(change, "visible", false);
        verify(dialog.ready);
        dialog.change("2");
        tryCompare(change, "opened", true);
        findChild(change, "ticket-confirm-change").clicked();
        compare(api.sent[1].action, "form");
        compare(api.sent[1].data.type, "2");
        compare(api.drafts.jira1.values, {});
        api.ticketActionFinished("local","jira1",{},"Offline");
        verify(!dialog.ready && !dialog.busy);
        compare(api.drafts.jira1.title, api.taskById("local").title);
        dialog.close();
    }

    function test_explicit_confirmation_uses_only_the_reviewed_form_and_current_source() {
        const dialog = start();
        const api = dialog.controller;
        const body = findChild(dialog, "ticket-body");
        body.text = "Approved text";
        const fields = check(dialog);
        dialog.ask();
        const confirm = findChild(dialog, "ticket-confirm");
        tryCompare(confirm, "opened", true);
        const send = findChild(confirm, "ticket-confirm-send");
        verify(send.enabled);
        verify(confirm.eyebrow.includes("Разработка") && confirm.eyebrow.includes("PAY"));
        verify(confirm.fact.includes("Биллинг") && confirm.fact.includes("Approved text"));
        fields.put("team", "28");
        verify(!send.enabled);
        verify(!confirm.fact.includes("Платформа"));
        keyClick(Qt.Key_Escape);
        tryCompare(confirm, "visible", false);
        compare(api.sent.length, 1);
        dialog.ask();
        tryCompare(confirm, "opened", true);
        verify(confirm.fact.includes("Платформа"));
        api.available = [api.available[1]];
        send.clicked();
        tryCompare(dialog, "visible", false);
        compare(api.sent.length, 1);
    }

    function test_recovery_requires_explicit_remote_and_local_choices_and_rechecks_after_changes() {
        const dialog = createTemporaryObject(ticket, host);
        const api = dialog.controller;
        api.drafts.jira1 = {pending:true, project:"PAY", title:"Fix", body:"Keep private"};
        dialog.start("local");
        tryCompare(dialog, "opened", true);
        dialog.request("find");
        api.ticketActionFinished("local","jira1",{candidates:[
            {key:"PAY-88",author:"Anna",created:"2026-03-20T14:12:00Z"},
            {key:"PAY-23",author:"Boris",created:"2026-03-20T13:03:00Z"}
        ]}, "");
        const picker = findChild(dialog, "ticket-resolution");
        const verifyButton = findChild(dialog, "ticket-lookup");
        tryVerify(() => picker.visible && picker.activeFocus);
        compare(findChild(dialog, "ticket-key").text, "");
        verify(!verifyButton.enabled && picker.textAt(2).includes("PAY-23"));
        dialog.request("verify");
        compare(api.sent.length, 1);
        picker.activated(2);
        verify(verifyButton.enabled);
        verifyButton.clicked();
        compare(api.sent[1], {id:"local",source:"jira1",action:"verify",data:{project:"PAY",lookup:"PAY-23"}});
        api.drafts.jira1.receipt = "PAY-23";
        const matches = {key:"PAY-23", url:"https://issues.example.test/browse/PAY-23",localChoices:[
            {choice:"first",id:"A",title:"Fix",archived:true},
            {choice:"second",id:"B",title:"Fix",column:"Next"}
        ]};
        api.ticketActionFinished("local","jira1",matches,"");
        verify(!verifyButton.enabled && picker.textAt(1).includes(I18n.t("filter.archived")));
        picker.activated(2);
        verifyButton.clicked();
        compare(api.sent[2].data.localChoice, "second");
        matches.localChoices[1].choice = "newer";
        api.ticketActionFinished("local","jira1",matches,"");
        verify(!verifyButton.enabled);
        picker.activated(2);
        verifyButton.clicked();
        compare(api.sent[3].data.localChoice, "newer");
        api.ticketActionFinished("local","jira1",{linked:"B",key:"PAY-23",url:matches.url,title:"Fix"},"");
        verify(!picker.visible && !verifyButton.visible && findChild(dialog, "ticket-open").visible);
        verify(api.sent.every(request => request.action !== "create" && !request.data.body));
    }

    function test_recovery_rechecks_a_vanished_copy_and_forgets_only_generated_keys() {
        const dialog = createTemporaryObject(ticket, host);
        const api = dialog.controller;
        api.drafts.jira1 = {pending:true, project:"PAY", title:"Fix", body:"Keep private"};
        dialog.start("local");
        tryCompare(dialog, "opened", true);
        const picker = findChild(dialog, "ticket-resolution");
        const key = findChild(dialog, "ticket-key");
        const verifyButton = findChild(dialog, "ticket-lookup");
        dialog.request("find");
        api.ticketActionFinished("local","jira1",{candidate:"PAY-88"},"");
        compare(key.text, "PAY-88");
        dialog.request("find");
        api.ticketActionFinished("local","jira1",{},"Offline");
        verify(!picker.visible && !verifyButton.enabled && !key.text);
        key.text = "PAY-23";
        dialog.request("find");
        api.ticketActionFinished("local","jira1",{},"Offline");
        compare(key.text, "PAY-23");
        dialog.request("verify");
        api.drafts.jira1.receipt = key.text;
        api.ticketActionFinished("local","jira1",{key:"PAY-23",localChoices:[
            {choice:"first",id:"A",title:"Fix"}, {choice:"second",id:"B",title:"Fix"}
        ]}, "");
        picker.activated(2);
        verifyButton.clicked();
        compare(api.sent[4].data.localChoice, "second");
        api.ticketActionFinished("local","jira1",{},I18n.t("ticketForm.linkFailed"));
        verify(!picker.visible && verifyButton.enabled && dialog.pending);
        verifyButton.clicked();
        compare(api.sent[5].data, {project:"PAY",lookup:"PAY-23"});
        verify(api.sent.every(request => request.action !== "create"));
    }

    function test_reopen_starts_at_the_pending_account_and_marks_multiple_outcomes() {
        const dialog = createTemporaryObject(ticket, host);
        const api = dialog.controller;
        api.drafts.git2 = {pending:true, project:"work/api", title:"Fix", receipt:"23", body:"Git draft"};
        dialog.start("local");
        tryCompare(dialog, "opened", true);
        const sources = findChild(dialog, "ticket-source");
        compare(dialog.source.key, "git2");
        compare(sources.currentIndex, 1);
        verify(sources.textAt(1).includes(I18n.t("ticketForm.needsCheck")));
        compare(findChild(dialog, "ticket-key").text, "23");
        verify(dialog.pending && !findChild(dialog, "ticket-create").visible);
        dialog.close();
        tryCompare(dialog, "visible", false);
        api.drafts.jira1 = {pending:true, project:"PAY", title:"Fix", body:"Jira draft"};
        dialog.start("local");
        tryCompare(dialog, "opened", true);
        tryVerify(() => sources.activeFocus);
        verify(sources.textAt(0).includes(I18n.t("ticketForm.needsCheck")));
        verify(sources.textAt(1).includes(I18n.t("ticketForm.needsCheck")));
        keyClick(Qt.Key_Space);
        tryCompare(sources.popup, "opened", true);
        keyClick(Qt.Key_End);
        keyClick(Qt.Key_Return);
        tryCompare(sources.popup, "visible", false);
        tryVerify(() => findChild(dialog, "ticket-lookup").activeFocus);
        compare(sources.currentValue, "git2");
        compare(findChild(dialog, "ticket-body").text, "Git draft");
        compare(findChild(dialog, "ticket-key").text, "23");
        verify(dialog.pending && !dialog.canCreate);
        compare(api.sent.length, 0);
        findChild(dialog, "ticket-lookup").clicked();
        compare(api.sent[0].action, "verify");
        compare(api.sent[0].source, "git2");
        api.drafts.git2 = {};
        api.ticketActionFinished("local","git2",{linked:"B",key:"23",title:"Fix"},"");
        verify(!sources.textAt(1).includes(I18n.t("ticketForm.needsCheck")));
        verify(sources.textAt(0).includes(I18n.t("ticketForm.needsCheck")));
        compare(sources.currentIndex, 1);
        compare(sources.currentValue, "git2");
        sources.activated(0);
        verify(dialog.pending && !dialog.receipt);
        compare(findChild(dialog, "ticket-body").text, "Jira draft");
        compare(api.sent.length, 1);
        sources.activated(1);
        api.drafts.jira1 = {};
        api.ticketActionFinished("local","jira1",{linked:"A",key:"PAY-88"},"");
        verify(!sources.textAt(0).includes(I18n.t("ticketForm.needsCheck")));
        compare(sources.currentIndex, 1);
        compare(sources.currentValue, "git2");
        compare(dialog.source.key, "git2");
        verify(!dialog.linked.linked);
    }

    function test_unknown_outcome_blocks_repeated_creation_and_allows_verification() {
        const dialog = start();
        const api = dialog.controller;
        check(dialog);
        dialog.ask();
        const confirm = findChild(dialog, "ticket-confirm");
        tryCompare(confirm, "opened", true);
        findChild(confirm, "ticket-confirm-send").clicked();
        compare(api.sent.length, 2);
        compare(api.sent[1].action, "create");
        api.drafts.jira1 = Object.assign({},api.drafts.jira1,{pending:true,receipt:"PAY-12"});
        api.ticketActionFinished("local","other",{},"wrong");
        verify(dialog.busy);
        api.ticketActionFinished("local","jira1",{},"Disconnected");
        verify(!dialog.ready && dialog.pending);
        verify(!findChild(dialog, "ticket-create").visible);
        dialog.ask();
        compare(api.sent.length, 2);
        findChild(dialog, "ticket-lookup").clicked();
        compare(api.sent[2].action, "verify");
        compare(api.sent[2].data.lookup, "PAY-12");
        api.ticketActionFinished("local","jira1",{linked:"target",key:"PAY-12",title:"Verified"},"");
        tryVerify(() => findChild(dialog, "ticket-open").visible);
        api.activeProfileId = "personal";
        api.activeProfileChanged();
        tryCompare(dialog, "visible", false);
        compare(findChild(dialog, "ticket-body").text, "");
        compare(dialog.taskId, "");
    }

    function test_read_only_opens_creation_rights_for_the_selected_connection() {
        const dialog = start();
        const api = dialog.controller;
        dialog.selectSource(1);
        verify(!dialog.canCreate);
        findChild(dialog, "ticket-permissions").clicked();
        compare(api.route, "gitlab|int-write-create-gitlab");
        tryCompare(dialog, "visible", false);
        compare(api.sent.length, 0);
    }

    function test_creation_failure_reports_the_actual_provider_and_preserves_read_access() {
        const dialog = start();
        const api = dialog.controller;
        dialog.selectSource(1);
        const reason = findChild(dialog, "ticket-creation-hint");
        verify(reason.visible && reason.text.includes(I18n.t("settings.trk.writeCreate")));
        api.pausedFeatures = [{id:"edit:gitlab", kind:"noAccess", status:403}];
        verify(reason.text.includes(I18n.t("posting.denied").arg("GitLab").arg(403)));
        findChild(dialog, "ticket-permissions").clicked();
        compare(api.route, "gitlab|int-card-gitlab");
        tryCompare(dialog, "visible", false);
        compare(api.sent.length, 0);
    }

    function test_unavailable_creation_does_not_send_people_back_to_an_enabled_grant() {
        const dialog = start();
        const api = dialog.controller;
        dialog.selectSource(1);
        const button = findChild(dialog, "ticket-permissions");
        verify(button.visible);
        api.appSettings = {integrations:{gitlab:{writeCreate:true}}};
        verify(!button.visible && !dialog.canCreate);
        button.clicked();
        compare(api.route, "");
        compare(api.sent.length, 0);
    }

    function test_form_disambiguates_options_rejects_bad_dates_and_preserves_orphans() {
        const dialog = start();
        const fields = check(dialog);
        const form = dialog.controller.jiraForm();
        form.fields[0].options[1].label = "Биллинг";
        dialog.form = form;
        tryVerify(() => !!findChild(fields, "ticket-choice-team"));
        const box = findChild(fields, "ticket-choice-team");
        tryVerify(() => box.textAt(1).includes("12") && box.textAt(2).includes("28"));
        fields.put("due", "2026-02-29");
        verify(!fields.complete && fields.feedback.includes("Дата проверки"));
        fields.put("due", "2028-02-29");
        verify(fields.complete);
        fields.put("retired", "saved choice");
        verify(!fields.complete && fields.summary().includes("saved choice"));
        tryVerify(() => !!findChild(fields, "ticket-clear-retired"));
        findChild(fields, "ticket-clear-retired").clicked();
        verify(fields.complete && dialog.ready);
        fields.put("person", "a,b");
        verify(!fields.complete);
        fields.put("person", "a");
        verify(fields.complete);
        dialog.close();
    }

    function test_optional_controls_follow_required_ones_and_stale_summary_keeps_every_id() {
        const dialog = start();
        const fields = check(dialog);
        const toggle = findChild(fields, "ticket-optional-fields");
        const due = findChild(fields, "ticket-field-due");
        tryVerify(() => toggle.visible && toggle.mapToItem(fields, 0, 0).y > due.mapToItem(fields, 0, 0).y);
        toggle.clicked();
        tryVerify(() => !!findChild(fields, "ticket-query-person"));
        fields.put("person", "a");
        toggle.clicked();
        verify(findChild(fields, "ticket-query-person").visible);
        const summary = fields.summaryFor([{key:"env",kind:"many",label:"Target",
            options:[{id:"one",label:"One"},{id:"two",label:"Two"}]}],{env:"two,retired,one"});
        compare(summary, "Target · Two (two), retired, One (one)");
        dialog.close();
    }

    function test_a_long_description_follows_the_caret_and_tab_reaches_the_next_field() {
        const dialog = start();
        check(dialog);
        const scroll = findChild(dialog, "ticket-form-scroll");
        const body = findChild(dialog, "ticket-body");
        body.forceActiveFocus(Qt.TabFocusReason);
        body.text = "A long source line\n".repeat(120);
        body.cursorPosition = body.length;
        tryVerify(() => scroll.contentItem.contentY > 0);
        tryVerify(() => {
            const y = body.mapToItem(scroll, 0, body.cursorRectangle.y).y;
            return y >= 0 && y + body.cursorRectangle.height <= scroll.height;
        });
        const saved = body.text;
        keyClick(Qt.Key_Tab);
        tryVerify(() => !body.activeFocus);
        compare(body.text, saved);
        dialog.close();
    }
}
