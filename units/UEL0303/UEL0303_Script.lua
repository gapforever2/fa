--****************************************************************************
--**
--**  File     :  /cdimage/units/UEL0303/UEL0303_script.lua
--**  Author(s):  John Comes, David Tomandl, Jessica St. Croix
--**
--**  Summary  :  UEF Siege Assault Bot with Missile Pod Script
--**
--**  Copyright © 2005 Gas Powered Games, Inc.  All rights reserved.
--****************************************************************************

local TerranWeaponFile = import("/lua/terranweapons.lua")
local TWalkingLandUnit = import("/lua/terranunits.lua").TWalkingLandUnit
local TDFHeavyPlasmaCannonWeapon = TerranWeaponFile.TDFHeavyPlasmaCannonWeapon
local TSAMLauncher = TerranWeaponFile.TSAMLauncher

local MissileTargetCategories = categories.LAND * categories.MOBILE
local Attack = 10
local FormAttack = 11

---@class UEL0303MissileLauncher : TSAMLauncher
UEL0303MissileLauncher = ClassWeapon(TSAMLauncher) {

    ---@param self UEL0303MissileLauncher
    ---@param rateOfFire number
    RenderClockThread = function(self, rateOfFire)
        if self.CurrentRackSalvoNumber ~= 1 then
            return
        end
        local unit = self.unit
        local bp = self.Blueprint
        local rackSpacing = rateOfFire
        local rackFireTime = bp.MuzzleSalvoSize * (bp.MuzzleSalvoDelay or 0)
        -- The engine starts the next column on the first firing tick after reload.
        local reloadIntervals = math.ceil((rackFireTime + bp.RackSalvoReloadTime) / rackSpacing)
        local cycleTime = (self.NumRackBones - 1 + reloadIntervals) * rackSpacing
        local clockTime = math.round(10 * cycleTime)
        local totalTime = clockTime
        while clockTime >= 0 and
            not self:BeenDestroyed() and
            not unit.Dead do
            unit:SetWorkProgress(1 - clockTime / totalTime)
            clockTime = clockTime - 1
            WaitSeconds(0.1)
        end
    end,

    -- Keep the ground order for the entire column, even if the weapon acquires
    -- an entity between launches. The next column starts with a fresh order.
    CreateProjectileForWeapon = function(self, muzzle)
        local current = self:GetCurrentTarget()
        if self.CurrentSalvoNumber == 1 then
            self.GroundSalvoPosition = nil
            -- The secondary weapon can already have an auto-target even while
            -- the unit is executing an explicit attack-ground command.
            local order = self.unit:GetCommandQueue()[1]
            if order and (order.commandType == Attack or order.commandType == FormAttack) and not order.target then
                self.GroundSalvoPosition = Vector(order.x, order.y, order.z)
            elseif not current or not (current.IsUnit or current.GetSource) then
                self.GroundSalvoPosition = self:GetCurrentTargetPos()
            end
        end

        local ground = self.GroundSalvoPosition
        local target
        if ground then
            local x, _, z = self.unit:GetPositionXYZ()
            local distanceSq = VDist2Sq(x, z, ground[1], ground[3])
            local bp = self.Blueprint
            if distanceSq < bp.MinRadius * bp.MinRadius or distanceSq > bp.MaxRadius * bp.MaxRadius then
                return nil
            end
        else
            target = self:GetNextMissileTarget(current)
            if not target then
                return nil
            end
        end

        local proj = self:CreateProjectile(muzzle)
        if not proj or proj:BeenDestroyed() then
            return nil
        end
        proj.CreatedByWeapon = self
        proj:PassMetaDamage(self:GetDamageTable())
        if ground then
            proj:SetNewTargetGround(ground)
        else
            proj.OriginalTarget = target
            proj:SetNewTarget(target)
            self.MissileTargetLastShot[target.EntityId] = GetGameTick()
        end
        proj:StartFlight(muzzle)
        return proj
    end,

    -- Filter and select in one pass. Stop at the first unassigned enemy,
    -- otherwise use the one least recently targeted by this Titan.
    GetNextMissileTarget = function(self, current)
        local unit = self.unit
        local bp = self.Blueprint
        local x, _, z = unit:GetPositionXYZ()
        local radius = bp.MaxRadius
        local maxSq = radius * radius
        local minSq = bp.MinRadius * bp.MinRadius
        local lastShot = self.MissileTargetLastShot or {}
        self.MissileTargetLastShot = lastShot
        local chosen, oldest
        local targets = GetUnitsInRect(x - radius, z - radius, x + radius, z + radius)
        if targets then
            for _, target in targets do
                local last = lastShot[target.EntityId]
                if (not last or not oldest or last < oldest) and not target.Dead
                    and target.Army ~= unit.Army and not IsAlly(unit.Army, target.Army)
                    and EntityCategoryContains(MissileTargetCategories, target) then
                    local tx, _, tz = target:GetPositionXYZ()
                    local distanceSq = VDist2Sq(x, z, tx, tz)
                    if distanceSq >= minSq and distanceSq <= maxSq then
                        if not last then
                            return target
                        end
                        chosen, oldest = target, last
                    end
                end
            end
        end
        if chosen then
            return chosen
        end

        -- Keep the weapon's ordinary target (e.g. a building) as a fallback.
        if current and current.GetSource then
            current = current:GetSource()
        end
        if current and current.IsUnit and not current.Dead and not IsAlly(unit.Army, current.Army) then
            local tx, _, tz = current:GetPositionXYZ()
            local distanceSq = VDist2Sq(x, z, tx, tz)
            if distanceSq >= minSq and distanceSq <= maxSq then
                return current
            end
        end
    end,
}

---@class UEL0303 : TWalkingLandUnit
UEL0303 = ClassUnit(TWalkingLandUnit) {

    Weapons = {
        HeavyPlasma01 = ClassWeapon(TDFHeavyPlasmaCannonWeapon) {
            DisabledFiringBones = {
                'Torso', 'ArmR_B02', 'Barrel_R', 'ArmR_B03', 'ArmR_B04',
                'ArmL_B02', 'Barrel_L', 'ArmL_B03', 'ArmL_B04',
            },
        },
        MissilePod = ClassWeapon(UEL0303MissileLauncher) {},
    },
}

TypeClass = UEL0303
