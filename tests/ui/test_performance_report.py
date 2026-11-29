"""Run EXP collector and final-report Lua with controlled engine time/brains."""
from pathlib import Path
import re
import unittest

from lupa.lua51 import LuaRuntime

ROOT = Path(__file__).resolve().parents[2]


class PerformanceReportTest(unittest.TestCase):
    def runtime(self):
        source = (ROOT / 'lua/sim/score.lua').read_text(encoding='utf-8')
        # GAF's implicit table iteration is equivalent to pairs in this fixture.
        # No continue path is taken; fail if that assumption changes.
        source = re.sub(r'for (\w+, \w+) in (\w+) do', r'for \1 in pairs(\2) do', source)
        source = re.sub(r'\bcontinue\b', "error('unexpected continue in fixture')", source)
        # Expose the real initializer before its endless scoring loop. Resource
        # scoring and engine statistics have their own engine implementation.
        start = source.index('local function ScoreThread()')
        stop = source.index('    local NextTime = 0', start)
        initializer = source[start:stop].replace('local function ScoreThread()', 'function InitializeScore()') + 'end\n'
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute('''
            clock = 0
            categories = setmetatable({}, {__index=function() return 1 end})
            ScenarioInfo = {Options={}}
            Sync = {}; GameOverListeners = {}; threads = {}; warnings = {}
            function GetGameTimeSeconds() return clock end
            function ArmyIsCivilian() return false end
            function ForkThread(fn) table.insert(threads, fn) end
            function WaitSeconds() coroutine.yield() end
            function WARN(message) table.insert(warnings, message) end
            function brain(name)
                return {Nickname=name, BrainType='Human', defeated=false,
                    IsDefeated=function(self) return self.defeated end,
                    GetFactionIndex=function() return 1 end,
                    GetBlueprintStat=function() return 0 end,
                    GetUnitStats=function() return {} end}
            end
            ArmyBrains = {brain('A'), brain('B')}
        ''')
        lua.execute(source + '\n' + initializer + '''
            scores = ArmyScore
        ''')
        # ArmyScore is local to the chunk above; initializer shares its scope.
        lua.globals().InitializeScore()
        lua.execute('''
            function tick(time, a, b)
                clock = time
                scores[1].resources.massin.rate = a / 10
                scores[2].resources.massin.rate = b / 10
            end
            function sample()
                -- The real history thread is forked between resources/history.
                local thread = coroutine.create(threads[2])
                assert(coroutine.resume(thread))
                assert(coroutine.resume(thread))
            end
            function finish(time)
                clock = time
                init()
                GameOverListeners[1]()
            end
        ''')
        return lua

    def test_complete_minutes_and_no_duplicate_sample(self):
        lua = self.runtime()
        lua.execute('tick(59, 10, 20); sample(); tick(60, 10, 20); sample(); sample()')
        self.assertEqual(1, len(lua.globals().scores[1].performance.mass_income))
        self.assertEqual(10, lua.globals().scores[1].performance.mass_income[1])

    def test_defeated_player_keeps_zero_samples_until_end(self):
        lua = self.runtime()
        lua.execute('''
            tick(60, 10, 20); sample()
            ArmyBrains[1].defeated = true
            tick(120, 100, 30); sample()
            finish(180)
        ''')
        report = lua.globals().Sync.StatsToSend[1].performance
        self.assertEqual([10, 0, 0], list(report.mass_income.values()))
        self.assertEqual([True, False, False], list(report.mass_income_active.values()))
        self.assertEqual(180, report.duration)
        self.assertEqual(4, report.version)

    def test_final_partial_minute_does_not_create_extra_sample(self):
        lua = self.runtime()
        lua.execute('tick(60, 10, 20); sample(); finish(119)')
        report = lua.globals().Sync.StatsToSend[2].performance
        self.assertEqual(119, report.duration)
        self.assertEqual(1, len(report.mass_income))

    def test_negative_resource_rate_is_clamped(self):
        lua = self.runtime()
        lua.execute('tick(60, -1, 20); sample(); finish(60)')
        self.assertEqual(0, lua.globals().Sync.StatsToSend[1].performance.mass_income[1])

    def test_final_statistics_sync_survives_achievement_failure_once(self):
        lua = self.runtime()
        lua.execute('''
            tick(60, 10, 20); sample()
            ArmyBrains[1].GetBlueprintStat = function() error('engine stat failure') end
            finish(60)
            GameOverListeners[1]()
        ''')
        self.assertEqual(1, len(lua.globals().warnings))
        self.assertIsNotNone(lua.globals().Sync.StatsToSend)
        self.assertEqual(1, len(lua.globals().Sync.StatsToSend[1].performance.mass_income))


if __name__ == '__main__':
    unittest.main()
