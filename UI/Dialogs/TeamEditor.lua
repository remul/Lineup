local _, ns = ...
local L = ns.L
local Teams = ns.Teams

-- Window for creating and editing a team: name, group, target NPC, pets, script and notes.
local TeamEditor = {}
ns.TeamEditor = TeamEditor

local EXTRA_LEFT = ns.Dialogs.LEFT_BORDER_EXTRA
local EDITOR_WIDTH = 420 + EXTRA_LEFT
local EDITOR_HEIGHT = 650
local LABEL_WIDTH = 70
-- Window edge to the labels on the left.
local CONTENT_LEFT = 16 + EXTRA_LEFT
local PET_ICON_SIZE = 32
local PET_ICON_SPACING = 14

local editor, nameBox, groupDropdown, npcIDBox, targetNameBox, petIcons, scriptBox, scriptStatus, notesBox, saveButton, deleteButton
-- Show a message below the name and target boxes (see Dialogs.CreateInputError).
local ShowNameError, ShowTargetError
local fixAbilitiesButton
local editingTeam, draft, scriptCheck
-- The draft as opened, to tell whether closing loses changes (nil once saved or discarded). An
-- imported team isn't saved yet at all, so closing its editor always asks.
local original, isImport

local function CreateLabel(text, anchor, offsetY)
    local label = editor:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetPoint("TOPLEFT", anchor, "TOPLEFT", CONTENT_LEFT, offsetY)
    label:SetWidth(LABEL_WIDTH)
    label:SetJustifyH("LEFT")
    label:SetText(text)
    return label
end

-- The name box only takes a name once there's an NPC ID; until then it says "No target".
local function UpdateTarget()
    local hasTarget = draft.targetNpcID ~= nil
    targetNameBox:SetEnabled(hasTarget)
    targetNameBox:SetText(draft.targetName or "")
    targetNameBox.Placeholder:SetShown(draft.targetName == nil)
    targetNameBox.Placeholder:SetText(hasTarget and L["Name (optional)"] or L["No target"])
end

local function IsDirty()
    if not original then
        return false
    end
    return isImport or strtrim(nameBox:GetText()) ~= original.name or not tCompare(draft, original, 5)
end

local function DiscardPrompt()
    return format(L["Discard your changes to \"%s\"?"], original.name)
end

-- Shown before the script status: a check mark, a warning sign or a red cross.
local SCRIPT_STATUS_ICONS = {
    ok = "|TInterface\\RaidFrame\\ReadyCheck-Ready:16:16|t ",
    warning = "|TInterface\\DialogFrame\\UI-Dialog-Icon-AlertNew:16:16|t ",
    error = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:16:16|t ",
}
local SAVE_BUTTON_MIN_WIDTH = 100

-- Translated where they're shown (L[text]).
local SAVE_TEXTS = {
    error = "Save with Errors",
    warning = "Save with Warnings",
}

-- Sizes a button to its text, at least minWidth wide.
local function FitButton(button, minWidth)
    button:SetWidth(max(minWidth, button:GetFontString():GetStringWidth() + 24))
end

-- The script is checked against the team's pets too, so it's updated with them. A script with
-- problems can still be saved (to fix later), but the button says so. Abilities the script needs
-- that a pet can learn get a button to select them.
local function UpdateScriptStatus()
    scriptCheck = ns.Script.Check(draft.script, draft.pets)
    scriptStatus:SetText((SCRIPT_STATUS_ICONS[scriptCheck.level] or "") .. scriptCheck.summary)
    scriptStatus:SetTextColor(scriptCheck.color:GetRGB())

    local canFix = scriptCheck.fixes ~= nil and #scriptCheck.fixes > 0
    fixAbilitiesButton:SetShown(canFix)
    scriptStatus:SetPoint("RIGHT", canFix and fixAbilitiesButton or editor, canFix and "LEFT" or "RIGHT", canFix and -6 or -16, 0)

    saveButton:SetText(SAVE_TEXTS[scriptCheck.level] and L[SAVE_TEXTS[scriptCheck.level]] or SAVE)
    FitButton(saveButton, SAVE_BUTTON_MIN_WIDTH)
end

-- "1/1/2": which ability each slot picks ("-" when left open); empty without a fixed pet.
local function DescribeAbilityChoices(entry)
    local choices = Teams.GetAbilityChoices(entry)
    if not choices then
        return ""
    end
    return format("%s/%s/%s", choices[1] or "-", choices[2] or "-", choices[3] or "-")
end

-- Both abilities of each slot, the picked one bright and the other dimmed.
local function AddAbilitiesToTooltip(entry)
    local choices, list = Teams.GetAbilityChoices(entry)
    if not choices then
        return
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(L["Abilities"], NORMAL_FONT_COLOR:GetRGB())
    for index = 1, 3 do
        local first = ns.GetAbilityInfo(list[index])
        local second = ns.GetAbilityInfo(list[index + 3])
        local choice = choices[index]
        local firstShade = (choice == 1 or not choice) and 1 or 0.45
        local secondShade = (choice == 2 or not choice) and 1 or 0.45
        GameTooltip:AddDoubleLine(format("%d. %s", index, first), second,
            firstShade, firstShade, firstShade, secondShade, secondShade, secondShade)
    end
    if not (choices[1] and choices[2] and choices[3]) then
        GameTooltip:AddLine(L["\"-\" keeps whatever is selected in the journal."], 0.6, 0.6, 0.6, true)
    end
end

local function UpdatePets()
    for slot, icon in ipairs(petIcons) do
        local texture, _, _, missing = Teams.GetSlotDisplay(draft.pets[slot])
        icon.Texture:SetTexture(texture)
        icon.Texture:SetDesaturated(missing)
        icon.Abilities.Text:SetText(DescribeAbilityChoices(draft.pets[slot]))
        -- Random, leveling and empty slots have no abilities to pick, so nothing to hover or click.
        icon.Abilities:SetShown(Teams.GetAbilityChoices(draft.pets[slot]) ~= nil)
    end
    UpdateScriptStatus()
end

-- Menu to pick each ability slot's ability (or leave it open) for a fixed pet in the draft. It
-- stays open, so all three can be set in one go.
local function ShowAbilityMenu(owner, slot)
    local entry = draft.pets[slot]
    local choices, list = Teams.GetAbilityChoices(entry)
    if not choices then
        return
    end
    local function IsSelected(data)
        local selected = entry.abilities and entry.abilities[data.index]
        return selected == data.abilityID
    end
    local function Select(data)
        entry.abilities = entry.abilities or {}
        entry.abilities[data.index] = data.abilityID
        UpdatePets()
        return MenuResponse.Refresh
    end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        local _, name = Teams.GetSlotDisplay(entry)
        root:CreateTitle(name)
        for index = 1, 3 do
            root:CreateDivider()
            root:CreateTitle(format(L["Ability slot %d"], index))
            for _, abilityID in ipairs({ list[index], list[index + 3] }) do
                local abilityName, abilityIcon = ns.GetAbilityInfo(abilityID)
                root:CreateRadio(format("|T%s:16:16|t %s", abilityIcon, abilityName), IsSelected, Select,
                    { index = index, abilityID = abilityID })
            end
            root:CreateRadio(ns.MUTED_COLOR:WrapTextInColorCode(L["Keep current"]), IsSelected, Select, { index = index })
        end
    end)
end

-- Puts the pet picker's choice into a slot. A pet of the same species keeps the slot's ability
-- picks (and the breed the team asks for); another one starts with its first three abilities
-- (usable at any level). A leveling slot
-- keeps its leveling preferences when it already was one.
local function SetSlotPet(slot, pet)
    local entry = draft.pets[slot]
    if not pet.petID then
        if pet.leveling and entry.leveling then
            pet.preferences = entry.preferences
        end
        draft.pets[slot] = pet
        UpdatePets()
        return
    end
    local abilities
    if entry.speciesID == pet.speciesID and entry.abilities then
        abilities = CopyTable(entry.abilities)
    else
        local list = ns.GetSpeciesAbilities(pet.speciesID).ids
        abilities = { list[1], list[2], list[3] }
    end
    local breed = entry.speciesID == pet.speciesID and entry.breed or nil
    draft.pets[slot] = { petID = pet.petID, speciesID = pet.speciesID, abilities = abilities, breed = breed }
    UpdatePets()
end

-- The pet on the cursor, dragged from the Pet Journal (its list or loadout): petID, speciesID.
local function GetCursorPet()
    local kind, petID = GetCursorInfo()
    if kind ~= "battlepet" or not petID then
        return nil
    end
    return petID, C_PetJournal.GetPetInfoByPetID(petID)
end

-- Puts the pet on the cursor into a slot. If it's already in another slot, the two slots swap.
local function DropCursorPet(slot)
    local petID, speciesID = GetCursorPet()
    if not speciesID then
        return false
    end
    ClearCursor()
    for otherSlot, entry in ipairs(draft.pets) do
        if otherSlot ~= slot and entry.petID == petID then
            draft.pets[otherSlot], draft.pets[slot] = draft.pets[slot], entry
            UpdatePets()
            return true
        end
    end
    SetSlotPet(slot, { petID = petID, speciesID = speciesID })
    return true
end

local function Save()
    local name = strtrim(nameBox:GetText())
    if name == "" then
        ShowNameError(L["A team needs a name"])
        nameBox:SetFocus()
        return
    end
    if Teams:FindByName(name, editingTeam) then
        ShowNameError(L["Another team already has this name"])
        nameBox:SetFocus()
        return
    end
    draft.name = name
    local team = Teams:Save(editingTeam, draft)
    original = nil
    editor:Hide()
    ns.NotesWindow:Update(team)
    ns.TeamsPanel:Refresh()
end

local function Delete()
    local team = editingTeam
    ns.Dialogs.Confirm(format(L["Delete team \"%s\"?"], team.name), function()
        Teams:Delete(team) -- closes the editor (see OnTeamDeleted)
        ns.TeamsPanel:Refresh()
    end)
end

local function CreateEditor()
    editor = ns.Dialogs.CreateWindow("LineupPetBattlesTeamEditor", EDITOR_WIDTH, EDITOR_HEIGHT)
    editor.Inset:Hide()

    -- Name
    CreateLabel(L["Name"], editor, -40)
    nameBox = CreateFrame("EditBox", nil, editor, "InputBoxTemplate")
    nameBox:SetPoint("TOPLEFT", CONTENT_LEFT + LABEL_WIDTH + 6, -34)
    nameBox:SetPoint("RIGHT", -20, 0)
    nameBox:SetHeight(24)
    nameBox:SetAutoFocus(false)
    nameBox:SetScript("OnEnterPressed", Save)
    ShowNameError = ns.Dialogs.CreateInputError(nameBox)

    -- Group
    CreateLabel(L["Group"], editor, -76)
    groupDropdown = CreateFrame("DropdownButton", nil, editor, "WowStyle1DropdownTemplate")
    groupDropdown:SetPoint("TOPLEFT", CONTENT_LEFT + LABEL_WIDTH, -70)
    groupDropdown:SetWidth(220)
    -- The dropdown reads the selection while it's set up, before Open() has created a draft.
    ns.GroupEditor.SetupGroupDropdown(groupDropdown, function()
        return draft and draft.groupID
    end, function(groupID)
        draft.groupID = groupID
    end)

    -- Target
    CreateLabel(L["Target"], editor, -112)
    npcIDBox = CreateFrame("EditBox", nil, editor, "InputBoxTemplate")
    npcIDBox:SetPoint("TOPLEFT", CONTENT_LEFT + LABEL_WIDTH + 6, -106)
    npcIDBox:SetSize(70, 24)
    npcIDBox:SetAutoFocus(false)
    npcIDBox:SetNumeric(true)
    npcIDBox:SetMaxLetters(8)
    npcIDBox:SetScript("OnEnterPressed", EditBox_ClearFocus)
    npcIDBox:SetScript("OnTextChanged", function(box, userInput)
        if userInput then
            draft.targetNpcID = tonumber(box:GetText())
            draft.targetName = draft.targetNpcID and ns.Target.LookUpName(draft.targetNpcID)
            UpdateTarget()
        end
    end)
    ns.SetTooltip(npcIDBox, L["NPC ID"], L["Target the NPC and click \"Use Target\", or type its ID."])
    -- After the box's own OnTextChanged, which the error hooks.
    ShowTargetError = ns.Dialogs.CreateInputError(npcIDBox)

    local useTargetButton = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    useTargetButton:SetPoint("TOPRIGHT", -16, -106)
    useTargetButton:SetSize(90, 24)
    useTargetButton:SetText(L["Use Target"])
    useTargetButton:SetScript("OnClick", function()
        local npcID, name = ns.Target.GetNpc("target")
        if not npcID then
            ShowTargetError(L["Target an NPC first"])
            return
        end
        ShowTargetError(nil)
        draft.targetNpcID, draft.targetName = npcID, name
        npcIDBox:SetText(tostring(npcID))
        UpdateTarget()
    end)

    -- The target's name: filled in by "Use Target" or from the NPC ID when the game knows it, and
    -- can be typed for an NPC it doesn't.
    targetNameBox = CreateFrame("EditBox", nil, editor, "InputBoxTemplate")
    targetNameBox:SetPoint("LEFT", npcIDBox, "RIGHT", 12, 0)
    targetNameBox:SetPoint("RIGHT", useTargetButton, "LEFT", -8, 0)
    targetNameBox:SetHeight(24)
    targetNameBox:SetAutoFocus(false)
    targetNameBox:SetScript("OnEnterPressed", Save)
    targetNameBox.Placeholder = targetNameBox:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    targetNameBox.Placeholder:SetPoint("LEFT", 0, 0)
    targetNameBox.Placeholder:SetTextColor(ns.MUTED_COLOR:GetRGB())
    targetNameBox:HookScript("OnTextChanged", function(box, userInput)
        box.Placeholder:SetShown(box:GetText() == "")
        if userInput then
            local name = strtrim(box:GetText())
            draft.targetName = name ~= "" and name or nil
        end
    end)

    -- Pets
    CreateLabel(L["Pets"], editor, -156)
    petIcons = {}
    for slot = 1, 3 do
        -- Clicking the icon opens the pet picker for this slot; a pet dragged from the Pet Journal
        -- can be dropped on it.
        local icon = CreateFrame("Button", nil, editor)
        icon:SetSize(PET_ICON_SIZE, PET_ICON_SIZE)
        icon:SetPoint("TOPLEFT", CONTENT_LEFT + LABEL_WIDTH + 6 + (slot - 1) * (PET_ICON_SIZE + PET_ICON_SPACING), -146)
        icon:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        icon.Background = icon:CreateTexture(nil, "BACKGROUND")
        icon.Background:SetAllPoints()
        icon.Background:SetColorTexture(0, 0, 0, 0.5)
        icon.Texture = icon:CreateTexture(nil, "ARTWORK")
        icon.Texture:SetAllPoints()
        -- The slot's pet and abilities, and what a click does (hint).
        local function ShowTooltip(owner, hint)
            local entry = draft.pets[slot]
            local _, name, level, missing = Teams.GetSlotDisplay(entry)
            GameTooltip:SetOwner(owner, "ANCHOR_TOP")
            if name then
                GameTooltip:SetText(name, missing and 1 or nil, missing and 0.25 or nil, missing and 0.25 or nil)
                if level then
                    GameTooltip:AddLine(format(L["Level %d"], level), 1, 1, 1)
                end
                local breed = ns.Breeds.DescribeSlot(entry)
                if breed then
                    GameTooltip:AddLine(L["Breed: "] .. breed, 1, 1, 1)
                end
                AddAbilitiesToTooltip(entry)
            else
                GameTooltip:SetText(L["Any pet"], GRAY_FONT_COLOR:GetRGB())
            end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(hint, 0, 1, 0)
            GameTooltip:Show()
        end
        icon:SetScript("OnEnter", function(button)
            ShowTooltip(button, GetCursorPet() and L["Drop to put this pet here."]
                or L["Click to choose a pet, or drag one here from the Pet Journal."])
        end)
        icon:SetScript("OnLeave", GameTooltip_Hide)
        icon:SetScript("OnReceiveDrag", function()
            DropCursorPet(slot)
        end)
        icon:SetScript("OnClick", function()
            GameTooltip:Hide()
            if DropCursorPet(slot) then
                return
            end
            local taken = {}
            for otherSlot, entry in ipairs(draft.pets) do
                if otherSlot ~= slot and entry.petID then
                    taken[entry.petID] = true
                end
            end
            ns.PetPicker:Open(editor, slot, taken, function(pet)
                SetSlotPet(slot, pet)
            end)
        end)

        -- The picked abilities under the icon, e.g. "1/1/2"; hovering shows their names, clicking
        -- changes them.
        icon.Abilities = CreateFrame("Button", nil, editor)
        icon.Abilities:SetPoint("TOP", icon, "BOTTOM", 0, -2)
        icon.Abilities:SetSize(PET_ICON_SIZE + 6, 12)
        icon.Abilities:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        icon.Abilities.Text = icon.Abilities:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        icon.Abilities.Text:SetAllPoints()
        icon.Abilities:SetScript("OnEnter", function(button)
            ShowTooltip(button, L["Click to change the abilities."])
        end)
        icon.Abilities:SetScript("OnLeave", GameTooltip_Hide)
        icon.Abilities:SetScript("OnClick", function(button)
            GameTooltip:Hide()
            ShowAbilityMenu(button, slot)
        end)
        petIcons[slot] = icon
    end

    local usePetsButton = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    usePetsButton:SetPoint("TOPRIGHT", -16, -150)
    usePetsButton:SetSize(150, 24)
    usePetsButton:SetText(L["Use Current Pets"])
    usePetsButton:SetScript("OnClick", function()
        draft.pets = Teams:CaptureLoadout()
        UpdatePets()
    end)
    ns.SetTooltip(usePetsButton, L["Use Current Pets"],
        L["Replace this team's pets and abilities with the pets in your journal."])

    -- Script
    local scriptLabel = CreateLabel(L["Script"], editor, -198)
    local scriptHint = editor:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    scriptHint:SetPoint("LEFT", scriptLabel, "RIGHT", 0, 0)
    scriptHint:SetTextColor(ns.MUTED_COLOR:GetRGB())
    scriptHint:SetText(L["Paste a tdBattlePetScript script, e.g. from Xu-Fu's Pet Guides"])

    local scriptInset = CreateFrame("Frame", nil, editor, "InsetFrameTemplate")
    scriptInset:SetPoint("TOPLEFT", 14 + EXTRA_LEFT, -216)
    scriptInset:SetPoint("RIGHT", -14, 0)
    scriptInset:SetHeight(170)

    scriptBox = ns.Dialogs.CreateMultiLineEditBox(scriptInset, EDITOR_WIDTH - 80, function(box, userInput)
        if userInput then
            draft.script = box:GetText()
            UpdateScriptStatus()
        end
    end)

    -- Selects the abilities the script needs on pets that can learn them (see Script.Check).
    fixAbilitiesButton = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    fixAbilitiesButton:SetPoint("TOPRIGHT", scriptInset, "BOTTOMRIGHT", 0, -3)
    fixAbilitiesButton:SetHeight(20)
    fixAbilitiesButton:SetText(L["Select Script Abilities"])
    FitButton(fixAbilitiesButton, 0)
    fixAbilitiesButton:Hide()
    fixAbilitiesButton:SetScript("OnClick", function()
        ns.Script.ApplyFixes(draft.pets, scriptCheck.fixes)
        UpdatePets()
    end)
    fixAbilitiesButton:SetScript("OnEnter", function(button)
        GameTooltip:SetOwner(button, "ANCHOR_TOP")
        GameTooltip:SetText(L["Select Script Abilities"])
        for _, fix in ipairs(scriptCheck.fixes) do
            local _, petName = Teams.GetSlotDisplay(draft.pets[fix.slot])
            local abilityName = ns.GetAbilityInfo(fix.abilityID)
            GameTooltip:AddDoubleLine(format(L["Slot %d: %s"], fix.slot, petName), abilityName, 1, 1, 1, 0, 1, 0)
        end
        GameTooltip:Show()
    end)
    fixAbilitiesButton:SetScript("OnLeave", GameTooltip_Hide)

    scriptStatus = editor:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    scriptStatus:SetPoint("TOPLEFT", scriptInset, "BOTTOMLEFT", 4, -5)
    scriptStatus:SetPoint("RIGHT", -16, 0)
    scriptStatus:SetJustifyH("LEFT")
    scriptStatus:SetWordWrap(false)

    -- The status line shows the first problem; hovering it lists them all.
    local scriptStatusHover = CreateFrame("Frame", nil, editor)
    scriptStatusHover:SetAllPoints(scriptStatus)
    scriptStatusHover:SetScript("OnEnter", function(frame)
        if scriptCheck.level == "none" then
            return
        end
        GameTooltip:SetOwner(frame, "ANCHOR_BOTTOM")
        GameTooltip:SetText(L["Script"])
        ns.Script.AddCheckToTooltip(GameTooltip, scriptCheck)
        GameTooltip:Show()
    end)
    scriptStatusHover:SetScript("OnLeave", GameTooltip_Hide)

    -- Notes
    local notesLabel = CreateLabel(L["Notes"], editor, -420)
    local notesHint = editor:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    notesHint:SetPoint("LEFT", notesLabel, "RIGHT", 0, 0)
    notesHint:SetTextColor(ns.MUTED_COLOR:GetRGB())
    notesHint:SetText(L["Shown in the team's tooltip and in Pop Out Notes"])

    local notesInset = CreateFrame("Frame", nil, editor, "InsetFrameTemplate")
    notesInset:SetPoint("TOPLEFT", 14 + EXTRA_LEFT, -438)
    notesInset:SetPoint("BOTTOMRIGHT", -14, 56)

    notesBox = ns.Dialogs.CreateMultiLineEditBox(notesInset, EDITOR_WIDTH - 80, function(box, userInput)
        if userInput then
            local notes = box:GetText()
            draft.notes = notes ~= "" and notes or nil
        end
    end)

    -- Closing with unsaved changes (Escape, Cancel or the close button) asks first; No opens the
    -- editor again as it was.
    editor:HookScript("OnHide", function()
        if editor:IsShown() then
            return -- only a parent was hidden (e.g. the whole UI)
        end
        if not IsDirty() then
            original = nil
            return
        end
        ns.Dialogs.Ask(DiscardPrompt(), function()
            original = nil
        end, function()
            editor:Show()
            editor:Raise()
        end)
    end)

    -- Buttons
    saveButton = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    saveButton:SetPoint("BOTTOMRIGHT", -8, 6)
    saveButton:SetSize(SAVE_BUTTON_MIN_WIDTH, 22)
    saveButton:SetText(SAVE)
    saveButton:SetScript("OnClick", Save)

    local cancelButton = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    cancelButton:SetPoint("RIGHT", saveButton, "LEFT", -4, 0)
    cancelButton:SetSize(100, 22)
    cancelButton:SetText(CANCEL)
    cancelButton:SetScript("OnClick", function()
        editor:Hide()
    end)

    deleteButton = CreateFrame("Button", nil, editor, "UIPanelButtonTemplate")
    deleteButton:SetPoint("BOTTOMLEFT", 8 + EXTRA_LEFT, 6)
    deleteButton:SetSize(100, 22)
    deleteButton:SetText(DELETE)
    deleteButton:SetScript("OnClick", Delete)
end

-- Closes the editor when the team it edits was deleted (team nil: all teams were), so Save can't
-- write into a team that's no longer in the list. A new team's editor stays open.
function TeamEditor:OnTeamDeleted(team)
    if editor and editor:IsShown() and editingTeam and (team == nil or team == editingTeam) then
        original = nil
        editor:Hide()
    end
end

-- Opens the editor for a team, or for a new team when team is nil. A new team starts from the
-- current loadout, or from initialDraft when given (used by imports).
function TeamEditor:Open(team, initialDraft)
    if not editor then
        CreateEditor()
    end
    -- Opening another team over unsaved changes asks first.
    if editor:IsShown() and IsDirty() then
        ns.Dialogs.Ask(DiscardPrompt(), function()
            original = nil
            self:Open(team, initialDraft)
        end, nop)
        return
    end

    editingTeam = team
    draft = initialDraft or Teams:CreateDraft(team)
    ns.PetPicker:Hide()

    editor:SetTitle(team and L["Edit Team"] or (initialDraft and L["Import Team"]) or L["New Team"])
    nameBox:SetText(draft.name)
    ShowNameError(nil)
    ShowTargetError(nil)
    npcIDBox:SetText(draft.targetNpcID and tostring(draft.targetNpcID) or "")
    scriptBox:SetText(draft.script)
    notesBox:SetText(draft.notes or "")
    deleteButton:SetShown(team ~= nil)
    groupDropdown:GenerateMenu()
    UpdateTarget()
    UpdatePets()
    original, isImport = CopyTable(draft), initialDraft ~= nil

    ns.Dialogs.PlaceWindow(editor)
    editor:Show()
    editor:Raise()

    if not team then
        nameBox:SetFocus()
        nameBox:HighlightText()
    end
end
