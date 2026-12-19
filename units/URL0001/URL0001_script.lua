-----------------------------------------------------------------------------------------
-- File     :  /cdimage/units/URL0001/URL0001_script.lua
-- Author(s):  John Comes, David Tomandl, Jessica St. Croix, Gordon Duclos, Andres Mendez
-- Summary  :  Cybran Commander Unit Script
-- Copyright © 2005 Gas Powered Games, Inc.  All rights reserved.
-----------------------------------------------------------------------------------------

---@alias CybranACUEnhancementBuffType
---| "ACUCLOAKBONUS"
---| "ACUSTEALTHBONUS"
---| "ACUSTEALTHFIELDBONUS"
---| "ACUBUILDRATE"
---| "ACUUPGRADEDMG"

---@alias CybranACUEnhancementBuffName        # BuffType
---| "CybranACUCloakBonus"                    # ACUCLOAKBONUS
---| "CybranACUStealthBonus"                  # ACUSTEALTHBONUS
---| "CybranACUStealthFieldBonus"             # ACUSTEALTHFIELDBONUS
---| "CybranACUT2BuildRate"                   # ACUBUILDRATE
---| "CybranACUT3BuildRate"                   # ACUBUILDRATE
---| "CybranACUNanoBonus"                     # ACUREGENRATE


local ACUUnit = import("/lua/defaultunits.lua").ACUUnit
local CCommandUnit = import("/lua/cybranunits.lua").CCommandUnit
local CWeapons = import("/lua/cybranweapons.lua")
local EffectUtil = import("/lua/effectutilities.lua")
local Buff = import("/lua/sim/buff.lua")
local CCannonMolecularWeapon = CWeapons.CCannonMolecularWeapon
local ACUDeathWeapon = import("/lua/sim/defaultweapons.lua").ACUDeathWeapon
local CDFHeavyMicrowaveLaserGeneratorCom = CWeapons.CDFHeavyMicrowaveLaserGeneratorCom
local CDFOverchargeWeapon = CWeapons.CDFOverchargeWeapon
local CANTorpedoLauncherWeapon = CWeapons.CANTorpedoLauncherWeapon
local StealthFieldAuraVisualId = 'StealthFieldCybranACU'

---@class URL0001 : ACUUnit, CCommandUnit
---@field HasStealthEnh? true
---@field HasStealthFieldEnh? true
---@field HasCloakEnh? true
---@field normalRange number # caches gun range to adjust the unit AI controller dummy weapon's range on layer change depending on active enhancements
---@field torpRange number # caches torpedo range to adjust the unit AI controller dummy weapon's range on layer change depending on active enhancements
URL0001 = ClassUnit(ACUUnit, CCommandUnit) {
    AuraVisuals = {
        [StealthFieldAuraVisualId] = {
            IsActive = function(self)
                return self.HasStealthFieldEnh == true
                    and self:IsIntelEnabled('RadarStealthField')
                    and self:IsIntelEnabled('SonarStealthField')
            end,
            Color = 'ff804516',
            Thickness = 0.12,
            GetRadius = function(self)
                return self:GetIntelRadius('RadarStealthField') or 0
            end,
        },
    },

    Weapons = {
        DeathWeapon = ClassWeapon(ACUDeathWeapon) {},
        RightRipper = ClassWeapon(CCannonMolecularWeapon) {},
        Torpedo = ClassWeapon(CANTorpedoLauncherWeapon) {},
        ---@class MLG : CDFHeavyMicrowaveLaserGeneratorCom
        MLG = ClassWeapon(CDFHeavyMicrowaveLaserGeneratorCom) {
            DisabledFiringBones = { 'Turret_Muzzle_03' },

            ---@param self MLG
            ---@param transportstate boolean
            SetOnTransport = function(self, transportstate)
                CDFHeavyMicrowaveLaserGeneratorCom.SetOnTransport(self, transportstate)
                self.Trash:Add(ForkThread(self.OnTransportWatch, self))
            end,

            ---@param self MLG
            OnTransportWatch = function(self)
                while self:GetOnTransport() do
                    self:PlayFxBeamEnd()
                    self:SetWeaponEnabled(false)
                    WaitTicks(4)
                end
            end,
        },

        OverCharge = ClassWeapon(CDFOverchargeWeapon) {},
        AutoOverCharge = ClassWeapon(CDFOverchargeWeapon) {},
    },

    ---@param self URL0001
    __init = function(self)
        ACUUnit.__init(self, 'RightRipper')
    end,

    --- Recalculates upkeep for every installed and currently active stealth
    --- system. The ACU can use its right-arm field together with either the
    --- personal stealth generator or the personal cloaking generator.
    ---@param self URL0001
    RefreshStealthMaintenanceConsumption = function(self, forceStealthField)
        local enhancements = self.Blueprint.Enhancements
        local upkeep = 0

        if self.HasStealthEnh
            and self:IsIntelEnabled('RadarStealth')
            and self:IsIntelEnabled('SonarStealth')
        then
            upkeep = upkeep
                + (enhancements.StealthGeneratorCybran.MaintenanceConsumptionPerSecondEnergy or 0)
        end

        if self.HasStealthFieldEnh
            and (
                forceStealthField
                or (
                    self:IsIntelEnabled('RadarStealthField')
                    and self:IsIntelEnabled('SonarStealthField')
                )
            )
        then
            upkeep = upkeep
                + (enhancements.StealthFieldGeneratorCybran.MaintenanceConsumptionPerSecondEnergy or 0)
        end

        if self.HasCloakEnh and self:IsIntelEnabled('Cloak') then
            upkeep = upkeep
                + (enhancements.CloakingGeneratorCybran.MaintenanceConsumptionPerSecondEnergy or 0)
        end

        self:SetEnergyMaintenanceConsumptionOverride(upkeep)
        if upkeep > 0 then
            self:SetMaintenanceConsumptionActive()
        else
            self:SetMaintenanceConsumptionInactive()
        end
    end,

    --- Applies the torpedo system's movement bonus exclusively on the seabed.
    ---@param self URL0001
    ---@param enabled boolean
    SetTorpedoUnderwaterSpeed = function(self, enabled)
        local blueprint = self.Blueprint or self:GetBlueprint()
        local baseSpeed = blueprint.Physics.MaxSpeed or 1.7
        local enhancement = blueprint.Enhancements.NaniteTorpedoTubeCybran
        local underwaterSpeed = enhancement.NewUnderwaterSpeed or 2.2
        self:SetSpeedMult(enabled and underwaterSpeed / baseSpeed or 1)
    end,

    ---@param self URL0001
    OnCreate = function(self)
        ACUUnit.OnCreate(self)
        CCommandUnit.OnCreate(self)
        self:SetCapturable(false)
        self:HideBone('Back_Upgrade', true)
        self:HideBone('Right_Upgrade', true)
        if self.Blueprint.General.BuildBones then
            self:SetupBuildBones()
        end
        -- Restrict what enhancements will enable later
        self:AddBuildRestriction(categories.CYBRAN * (categories.BUILTBYTIER2COMMANDER + categories.BUILTBYTIER3COMMANDER))

        local wepBp = self.Blueprint.Weapon
        self.normalRange = 22
        self.torpRange = 60
        for k, v in wepBp do
            if v.Label == 'RightRipper' then
                self.normalRange = v.MaxRadius
            elseif v.Label == 'Torpedo' then
                self.torpRange = v.MaxRadius
            end
        end
    end,

    ---@param self URL0001
    ---@param builder Unit
    ---@param layer Layer
    OnStopBeingBuilt = function(self, builder, layer)
        ACUUnit.OnStopBeingBuilt(self, builder, layer)
        self:SetWeaponEnabledByLabel('RightRipper', true)
        self:SetWeaponEnabledByLabel('MLG', false)
        self:SetWeaponEnabledByLabel('Torpedo', false)
        self:SetTorpedoUnderwaterSpeed(false)
        self:SetMaintenanceConsumptionInactive()
        self:DisableUnitIntel('Enhancement', 'RadarStealth')
        self:DisableUnitIntel('Enhancement', 'SonarStealth')
        self:DisableUnitIntel('Enhancement', 'RadarStealthField')
        self:DisableUnitIntel('Enhancement', 'SonarStealthField')
        self:SetIntelRadius('RadarStealthField', 0)
        self:SetIntelRadius('SonarStealthField', 0)
        self:DisableUnitIntel('Enhancement', 'Cloak')
        self:SetIntelRadius('Sonar', 0)
        self:DisableUnitIntel('Enhancement', 'Sonar')
        self:HideBone('Back_Upgrade', true)
        self:HideBone('Right_Upgrade', true)
        self.Trash:Add(ForkThread(self.GiveInitialResources, self))
    end,

    ---@param self URL0001
    ---@param unitBeingBuilt Unit
    ---@param order string
    OnStartBuild = function(self, unitBeingBuilt, order)
        ACUUnit.OnStartBuild(self, unitBeingBuilt, order)
        self.UnitBeingBuilt = unitBeingBuilt
        self.UnitBuildOrder = order
        self.BuildingUnit = true
    end,


    ---------------------------------------------------------------------------
    --#region Enhancements

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementTeleporterCybran = function(self, bp)
        self:AddCommandCap('RULEUCC_Teleport')
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementTeleporterCybranRemove = function(self, bp)
        RemoveUnitEnhancement(self, 'TeleporterCybran')
        RemoveUnitEnhancement(self, 'TeleporterCybranRemove')
        self:RemoveCommandCap('RULEUCC_Teleport')
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementStealthGeneratorCybran = function(self, bp)
        self:AddToggleCap('RULEUTC_StealthToggle')
        self.HasStealthEnh = true
        self:EnableUnitIntel('Enhancement', 'RadarStealth')
        self:EnableUnitIntel('Enhancement', 'SonarStealth')
        if not Buffs['CybranACUStealthBonus'] then
            BuffBlueprint {
                Name = 'CybranACUStealthBonus',
                DisplayName = 'CybranACUStealthBonus',
                BuffType = 'ACUSTEALTHBONUS',
                Stacks = 'ALWAYS',
                Duration = -1,
                Affects = {
                    MaxHealth = {
                        Add = bp.NewHealth,
                        Mult = 1.0,
                    },
                    Regen = {
                        Add = bp.NewRegenRate,
                        Mult = 1.0,
                    }
                },
            }
        end
        if not Buff.HasBuff(self, 'CybranACUStealthBonus') then
            Buff.ApplyBuff(self, 'CybranACUStealthBonus')
        end
        self:RefreshStealthMaintenanceConsumption()
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementStealthGeneratorCybranRemove = function(self, bp)
        if not self.HasStealthFieldEnh then
            self:RemoveToggleCap('RULEUTC_StealthToggle')
            self:DisableUnitIntel('Enhancement', 'RadarStealth')
            self:DisableUnitIntel('Enhancement', 'SonarStealth')
        end
        self.HasStealthEnh = nil
        if Buff.HasBuff(self, 'CybranACUStealthBonus') then
            Buff.RemoveBuff(self, 'CybranACUStealthBonus')
        end
        self:RefreshStealthMaintenanceConsumption()
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementStealthFieldGeneratorCybran = function(self, bp)
        self:AddToggleCap('RULEUTC_StealthToggle')
        self.HasStealthFieldEnh = true
        local radius = bp.Radius or 24
        self:SetIntelRadius('RadarStealthField', radius)
        self:SetIntelRadius('SonarStealthField', radius)
        if not Buffs['CybranACUStealthFieldBonus'] then
            BuffBlueprint {
                Name = 'CybranACUStealthFieldBonus',
                DisplayName = 'CybranACUStealthFieldBonus',
                BuffType = 'ACUSTEALTHFIELDBONUS',
                Stacks = 'ALWAYS',
                Duration = -1,
                Affects = {
                    MaxHealth = {
                        Add = bp.NewHealth or 1750,
                        Mult = 1.0,
                    },
                },
            }
        end
        if not Buff.HasBuff(self, 'CybranACUStealthFieldBonus') then
            Buff.ApplyBuff(self, 'CybranACUStealthFieldBonus')
        end
        -- The field conceals both nearby allies and its carrier.
        self:EnableUnitIntel('Enhancement', 'RadarStealth')
        self:EnableUnitIntel('Enhancement', 'SonarStealth')
        self:EnableUnitIntel('Enhancement', 'RadarStealthField')
        self:EnableUnitIntel('Enhancement', 'SonarStealthField')
        -- A toggle cap added at runtime can retain the disabled script-bit
        -- state. Explicitly start the newly installed field enabled.
        self:SetScriptBit('RULEUTC_StealthToggle', false)
        self:RefreshStealthMaintenanceConsumption(true)
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementStealthFieldGeneratorCybranRemove = function(self, bp)
        self.HasStealthFieldEnh = nil
        if Buff.HasBuff(self, 'CybranACUStealthFieldBonus') then
            Buff.RemoveBuff(self, 'CybranACUStealthFieldBonus')
        end
        self:SetIntelRadius('RadarStealthField', 0)
        self:SetIntelRadius('SonarStealthField', 0)
        self:DisableUnitIntel('Enhancement', 'RadarStealthField')
        self:DisableUnitIntel('Enhancement', 'SonarStealthField')
        if self.HasCloakEnh then
            self:RemoveToggleCap('RULEUTC_StealthToggle')
            self:DisableUnitIntel('Enhancement', 'RadarStealth')
            self:DisableUnitIntel('Enhancement', 'SonarStealth')
        elseif not self.HasStealthEnh then
            self:RemoveToggleCap('RULEUTC_StealthToggle')
            self:DisableUnitIntel('Enhancement', 'RadarStealth')
            self:DisableUnitIntel('Enhancement', 'SonarStealth')
        end
        self:RefreshStealthMaintenanceConsumption()
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementGAP_SelfRepairSystemCybran = function(self, bp)
        if not Buffs['CybranACURegenerateBonus'] then
            BuffBlueprint {
                Name = 'CybranACURegenerateBonus',
                DisplayName = 'CybranACURegenerateBonus',
                BuffType = 'ACUNANO',
                Stacks = 'ALWAYS',
                Duration = -1,
                Affects = {
                    MaxHealth = {
                        Add = bp.NewHealth,
                        Mult = 1.0,
                    },
                    Regen = {
                        Add = bp.NewRegenRate,
                        Mult = 1.0,
                    }
                },
            }
        end
        if not Buff.HasBuff(self, 'CybranACURegenerateBonus') then
            Buff.ApplyBuff(self, 'CybranACURegenerateBonus')
        end
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementGAP_SelfRepairSystemCybranRemove = function(self, bp)
        -- remove prerequisites
        if not self.HasStealthFieldEnh then
            self:RemoveToggleCap('RULEUTC_StealthToggle')
            self:DisableUnitIntel('Enhancement', 'RadarStealth')
            self:DisableUnitIntel('Enhancement', 'SonarStealth')
        end
        self.HasStealthEnh = nil
        if Buff.HasBuff(self, 'CybranACUStealthBonus') then
            Buff.RemoveBuff(self, 'CybranACUStealthBonus')
        end

        -- remove repair system
        if Buff.HasBuff(self, 'CybranACURegenerateBonus') then
            Buff.RemoveBuff(self, 'CybranACURegenerateBonus')
        end
        self:RefreshStealthMaintenanceConsumption()
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementCloakingGeneratorCybran = function(self, bp)
        if not self.HasStealthFieldEnh then
            self:RemoveToggleCap('RULEUTC_StealthToggle')
        end
        self:AddToggleCap('RULEUTC_CloakToggle')
        self.HasStealthEnh = nil
        self.HasCloakEnh = true
        self:EnableUnitIntel('Enhancement', 'Cloak')
        if not Buffs['CybranACUCloakBonus'] then
            BuffBlueprint {
                Name = 'CybranACUCloakBonus',
                DisplayName = 'CybranACUCloakBonus',
                BuffType = 'ACUCLOAKBONUS',
                Stacks = 'ALWAYS',
                Duration = -1,
                Affects = {
                    MaxHealth = {
                        Add = bp.NewHealth,
                        Mult = 1.0,
                    },
                },
            }
        end
        if not Buff.HasBuff(self, 'CybranACUCloakBonus') then
            Buff.ApplyBuff(self, 'CybranACUCloakBonus')
        end
        self:RefreshStealthMaintenanceConsumption()
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementCloakingGeneratorCybranRemove = function(self, bp)
        -- remove the prerequisite stealth and nano-repair enhancements
        self:RemoveToggleCap('RULEUTC_CloakToggle')
        if not self.HasStealthFieldEnh then
            self:RemoveToggleCap('RULEUTC_StealthToggle')
            self:DisableUnitIntel('Enhancement', 'RadarStealth')
            self:DisableUnitIntel('Enhancement', 'SonarStealth')
        end
        self.HasStealthEnh = nil
        if Buff.HasBuff(self, 'CybranACUStealthBonus') then
            Buff.RemoveBuff(self, 'CybranACUStealthBonus')
        end
        if Buff.HasBuff(self, 'CybranACURegenerateBonus') then
            Buff.RemoveBuff(self, 'CybranACURegenerateBonus')
        end

        -- remove cloak
        self:DisableUnitIntel('Enhancement', 'Cloak')
        self.HasCloakEnh = nil
        if Buff.HasBuff(self, 'CybranACUCloakBonus') then
            Buff.RemoveBuff(self, 'CybranACUCloakBonus')
        end

        if not self.HasStealthFieldEnh and not self.HasStealthEnh then
            self:DisableUnitIntel('Enhancement', 'RadarStealth')
            self:DisableUnitIntel('Enhancement', 'SonarStealth')
            self:RemoveToggleCap('RULEUTC_StealthToggle')
        end
        self:RefreshStealthMaintenanceConsumption()
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementResourceAllocationCybran = function(self, bp)
        local bpEcon = self.Blueprint.Economy
        self:SetProductionPerSecondEnergy((bp.ProductionPerSecondEnergy + bpEcon.ProductionPerSecondEnergy) or 0)
        self:SetProductionPerSecondMass((bp.ProductionPerSecondMass + bpEcon.ProductionPerSecondMass) or 0)
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementResourceAllocationCybranRemove = function(self, bp)
        local bpEcon = self.Blueprint.Economy
        self:SetProductionPerSecondEnergy(bpEcon.ProductionPerSecondEnergy or 0)
        self:SetProductionPerSecondMass(bpEcon.ProductionPerSecondMass or 0)
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementEngineeringT2Cybran = function(self, bp)
        self.BuildBotTotal = 3
        local cat = ParseEntityCategory(bp.BuildableCategoryAdds)
        self:RemoveBuildRestriction(cat)
        if not Buffs['CybranACUT2BuildRate'] then
            BuffBlueprint {
                Name = 'CybranACUT2BuildRate',
                DisplayName = 'CybranACUT2BuildRate',
                BuffType = 'ACUBUILDRATE',
                Stacks = 'REPLACE',
                Duration = -1,
                Affects = {
                    BuildRate = {
                        Add = bp.NewBuildRate - self.Blueprint.Economy.BuildRate,
                        Mult = 1.0,
                    },
                    MaxHealth = {
                        Add = bp.NewHealth,
                        Mult = 1.0,
                    },
                    Regen = {
                        Add = bp.NewRegenRate,
                        Mult = 1.0,
                    },
                },
            }
        end
        Buff.ApplyBuff(self, 'CybranACUT2BuildRate')
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementEngineeringT2CybranRemove = function(self, bp)
        self.BuildBotTotal = 2
        local buildRate = self.Blueprint.Economy.BuildRate
        if not buildRate then return end
        self:RestoreBuildRestrictions()
        self:AddBuildRestriction(categories.CYBRAN *
            (categories.BUILTBYTIER2COMMANDER + categories.BUILTBYTIER3COMMANDER))
        if Buff.HasBuff(self, 'CybranACUT2BuildRate') then
            Buff.RemoveBuff(self, 'CybranACUT2BuildRate')
        end
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementT3EngineeringCybran = function(self, bp)
        self.BuildBotTotal = 4
        local cat = ParseEntityCategory(bp.BuildableCategoryAdds)
        self:RemoveBuildRestriction(cat)
        if not Buffs['CybranACUT3BuildRate'] then
            BuffBlueprint {
                Name = 'CybranACUT3BuildRate',
                DisplayName = 'CybranCUT3BuildRate',
                BuffType = 'ACUBUILDRATE',
                Stacks = 'REPLACE',
                Duration = -1,
                Affects = {
                    BuildRate = {
                        Add = bp.NewBuildRate - self.Blueprint.Economy.BuildRate,
                        Mult = 1.0,
                    },
                    MaxHealth = {
                        Add = bp.NewHealth,
                        Mult = 1.0,
                    },
                    Regen = {
                        Add = bp.NewRegenRate,
                        Mult = 1.0,
                    },
                },
            }
        end
        Buff.ApplyBuff(self, 'CybranACUT3BuildRate')
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementT3EngineeringCybranRemove = function(self, bp)
        self.BuildBotTotal = 2
        local buildRate = self.Blueprint.Economy.BuildRate
        if not buildRate then return end
        self:RestoreBuildRestrictions()
        if Buff.HasBuff(self, 'CybranACUT3BuildRate') then
            Buff.RemoveBuff(self, 'CybranACUT3BuildRate')
        end
        self:AddBuildRestriction(categories.CYBRAN * (categories.BUILTBYTIER2COMMANDER + categories.BUILTBYTIER3COMMANDER))
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementCoolingUpgradeCybran = function(self, bp)
        local wep = self:GetWeaponByLabel('RightRipper')
        wep:ChangeMaxRadius(bp.NewMaxRadius or 30)
        self.normalRange = bp.NewMaxRadius or 30
        wep:ChangeRateOfFire(bp.NewRateOfFire or 2)
        local microwave = self:GetWeaponByLabel('MLG')
        microwave:ChangeMaxRadius(bp.NewMaxRadius or 30)
        local oc = self:GetWeaponByLabel('OverCharge')
        oc:ChangeMaxRadius(bp.NewMaxRadius or 30)
        local aoc = self:GetWeaponByLabel('AutoOverCharge')
        aoc:ChangeMaxRadius(bp.NewMaxRadius or 30)
        if not (self.Layer == 'Seabed' and self:HasEnhancement('NaniteTorpedoTubeCybran')) then
            self:GetWeaponByLabel('DummyWeapon'):ChangeMaxRadius(self.normalRange)
        end
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementCoolingUpgradeCybranRemove = function(self, bp)
        local wep = self:GetWeaponByLabel('RightRipper')
        local wepBp = self.Blueprint.Weapon
        for _, v in wepBp do
            if v.Label == 'RightRipper' then
                local newRange = v.MaxRadius or 22
                wep:ChangeRateOfFire(v.RateOfFire or 1)
                wep:ChangeMaxRadius(newRange)
                self.normalRange = newRange
                self:GetWeaponByLabel('MLG'):ChangeMaxRadius(newRange)
                self:GetWeaponByLabel('OverCharge'):ChangeMaxRadius(newRange)
                self:GetWeaponByLabel('AutoOverCharge'):ChangeMaxRadius(newRange)
                self.normalRange = newRange
                if not (self.Layer == 'Seabed' and self:HasEnhancement('NaniteTorpedoTubeCybran')) then
                    self:GetWeaponByLabel('DummyWeapon'):ChangeMaxRadius(self.normalRange)
                end
                break
            end
        end
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementMicrowaveLaserGeneratorCybran = function(self, bp)
        self:SetWeaponEnabledByLabel('MLG', true)
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementMicrowaveLaserGeneratorCybranRemove = function(self, bp)
        self:SetWeaponEnabledByLabel('MLG', false)
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementNaniteTorpedoTubeCybran = function(self, bp)
        self:SetWeaponEnabledByLabel('Torpedo', true)
        self:SetIntelRadius('Sonar', bp.NewSonarRadius or 65)
        self:EnableUnitIntel('Enhancement', 'Sonar')
        self:SetTorpedoUnderwaterSpeed(self.Layer == 'Seabed')
        if self.Layer == 'Seabed' then
            self:GetWeaponByLabel('DummyWeapon'):ChangeMaxRadius(self.torpRange)
        end
    end,

    ---@param self URL0001
    ---@param bp UnitBlueprintEnhancement
    ProcessEnhancementNaniteTorpedoTubeCybranRemove = function(self, bp)
        self:SetWeaponEnabledByLabel('Torpedo', false)
        self:DisableUnitIntel('Enhancement', 'Sonar')
        self:SetIntelRadius('Sonar', 0)
        self:SetTorpedoUnderwaterSpeed(false)
        if self.Layer == 'Seabed' then
            self:GetWeaponByLabel('DummyWeapon'):ChangeMaxRadius(self.normalRange)
        end
    end,

    ---@param self URL0001
    ---@param enh CybranACUEnhancementBuffType
    CreateEnhancement = function(self, enh)
        ACUUnit.CreateEnhancement(self, enh)

        local bp = self.Blueprint.Enhancements[enh]

        if not bp then return end

        local ref = 'ProcessEnhancement' .. enh
        local handler = self[ref]
        if handler then
            handler(self, bp)
        else
            WARN("Missing enhancement: ", enh, " for unit: ", self:GetUnitId(), " note that the function name should be called: ", ref)
        end
    end,

    --#endregion

    -- Intel
    IntelEffects = {
        Cloak = {
            {
                Bones = {
                    'Head',
                    'Right_Turret',
                    'Left_Turret',
                    'Right_Arm_B01',
                    'Left_Arm_B01',
                    'Chest_Right',
                    'Chest_Left',
                    'Left_Leg_B01',
                    'Left_Leg_B02',
                    'Left_Foot_B01',
                    'Right_Leg_B01',
                    'Right_Leg_B02',
                    'Right_Foot_B01',
                },
                Scale = 1.0,
                Type = 'Cloak01',
            },
        },
        Field = {
            {
                Bones = {
                    'Head',
                    'Right_Turret',
                    'Left_Turret',
                    'Right_Arm_B01',
                    'Left_Arm_B01',
                    'Chest_Right',
                    'Chest_Left',
                    'Left_Leg_B01',
                    'Left_Leg_B02',
                    'Left_Foot_B01',
                    'Right_Leg_B01',
                    'Right_Leg_B02',
                    'Right_Foot_B01',
                },
                Scale = 1.6,
                Type = 'Cloak01',
            },
        },
    },

    ---@param self URL0001
    ShowEnhancementBones = function(self)
        ACUUnit.ShowEnhancementBones(self)

        -- Chest plates are listed as HideBones on MLG/NTT enhancements, so the base
        -- ShowEnhancementBones() hides them even when no RCH upgrade is installed.
        -- Restore default visibility unless a chest-replacing upgrade is active.
        if not (self:HasEnhancement('MicrowaveLaserGeneratorCybran') or self:HasEnhancement('NaniteTorpedoTubeCybran')) then
            self:ShowBone('Chest_Right', true)
            self:ShowBone('Chest_Left', true)
        end
    end,

    ---@param self URL0001
    ---@param intel? IntelType
    OnIntelEnabled = function(self, intel)
        ACUUnit.OnIntelEnabled(self, intel)
        self:RefreshStealthMaintenanceConsumption()
        if self.HasCloakEnh and self:IsIntelEnabled('Cloak') then
            if not self.IntelEffectsBag then
                self.IntelEffectsBag = {}
                self:CreateTerrainTypeEffects(self.IntelEffects.Cloak, 'FXIdle', self.Layer, nil, self.IntelEffectsBag)
            end
        elseif self.HasStealthFieldEnh
            and self:IsIntelEnabled('RadarStealthField')
            and self:IsIntelEnabled('SonarStealthField')
        then
            if not self.IntelEffectsBag then
                self.IntelEffectsBag = {}
                self:CreateTerrainTypeEffects(self.IntelEffects.Field, 'FXIdle', self.Layer, nil, self.IntelEffectsBag)
            end
        elseif self.HasStealthEnh and self:IsIntelEnabled('RadarStealth') and self:IsIntelEnabled('SonarStealth') then
            if not self.IntelEffectsBag then
                self.IntelEffectsBag = {}
                self:CreateTerrainTypeEffects(self.IntelEffects.Field, 'FXIdle', self.Layer, nil, self.IntelEffectsBag)
            end
        end
    end,

    ---@param self URL0001
    ---@param intel? IntelType
    OnIntelDisabled = function(self, intel)
        ACUUnit.OnIntelDisabled(self, intel)
        if self.IntelEffectsBag then
            EffectUtil.CleanupEffectBag(self, 'IntelEffectsBag')
            self.IntelEffectsBag = nil
        end
        self:RefreshStealthMaintenanceConsumption()
    end,

    --- Makes sure the ACU walks into the correct range for the target when it has/doesn't have the torpedo enhancement.
    ---@param self URL0001
    ---@param new any
    ---@param old any
    OnLayerChange = function(self, new, old)
        ACUUnit.OnLayerChange(self, new, old)
        local hasTorpedoSystem = self:HasEnhancement('NaniteTorpedoTubeCybran')
        self:SetTorpedoUnderwaterSpeed(new == 'Seabed' and hasTorpedoSystem)
        if self:GetWeaponByLabel('DummyWeapon') == nil then return end
        if new == "Seabed" and hasTorpedoSystem then
            self:GetWeaponByLabel('DummyWeapon'):ChangeMaxRadius(self.torpRange or 60)
        else
            self:GetWeaponByLabel('DummyWeapon'):ChangeMaxRadius(self.normalRange or 22)
        end
    end,
}

TypeClass = URL0001

--#region backwards compatibility

local Entity = import("/lua/sim/entity.lua").Entity

--#endregion
