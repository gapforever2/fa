"""Execute the lobby EXP selector and launch argument readers with Lua 5.1."""
from pathlib import Path
import os
import unittest

from lupa.lua51 import LuaRuntime

ROOT = Path(os.environ.get('GAF_GAME_SOURCE', Path(__file__).resolve().parents[2]))


class LobbyPerformanceTest(unittest.TestCase):
    def runtime(self):
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.execute((ROOT / 'lua/ui/lobby/performance.lua').read_text(encoding='utf8'))
        return lua

    def test_switching_mods_selects_independent_histories(self):
        lua = self.runtime()
        lua.execute("""
            local p = {Performance=-1.85, PerformanceGames=26,
                       PerformanceMnb=1.33, PerformanceMnbGames=5}
            local value, games, name = Select(p, {}, 'mnb-v33,mnb-v34')
            assert(value == -1.85 and games == 26 and name == 'EXP')
            value, games, name = Select(p, {['mnb-v34']=true}, 'mnb-v33,mnb-v34')
            assert(value == 1.33 and games == 5 and name == 'M&B EXP')
            value = Select(p, {['mnb-v34']=false}, 'mnb-v34')
            assert(value == -1.85)
            value = Select(p, {['unknown-mod']=true}, 'mnb-v34')
            assert(value == -1.85)
            assert(p.Performance == -1.85 and p.PerformanceMnb == 1.33)
        """)

    def test_zero_and_missing_mod_history_do_not_fall_back_to_standard(self):
        lua = self.runtime()
        lua.execute("""
            local mods = {mnb=true}
            local value, games = Select({Performance=12.5, PerformanceMnb=0,
                                        PerformanceMnbGames=2}, mods, 'mnb')
            assert(value == 0 and games == 2)
            value, games = Select({Performance=12.5}, mods, 'mnb')
            assert(value == nil and games == 0)
        """)

    def test_autolobby_accepts_all_exp_arguments(self):
        lua = self.runtime()
        lua.execute("""
            ClassSimple = function(t) return t end
            cli = {['/performance']='-1.85', ['/performancegames']='26',
                   ['/performancemnb']='1.33', ['/performancemnbgames']='5',
                   ['/performancemnbmods']='mnb-v33,mnb-v34'}
            GetCommandLineArg = function(key) return {cli[key]} end
        """)
        lua.execute((ROOT / 'lua/ui/lobby/autolobby/components/AutolobbyArguments.lua').read_text(encoding='utf8'))
        lua.execute("""
            local reader = AutolobbyArgumentsComponent
            reader.DebugWarn = function() error('rejected EXP argument') end
            assert(reader:GetCommandLineArgumentString('/performance', 'none') == '-1.85')
            assert(reader:GetCommandLineArgumentNumber('/performancegames', 0) == 26)
            assert(reader:GetCommandLineArgumentString('/performancemnb', 'none') == '1.33')
            assert(reader:GetCommandLineArgumentNumber('/performancemnbgames', 0) == 5)
            assert(reader:GetCommandLineArgumentString('/performancemnbmods', '') == 'mnb-v33,mnb-v34')
        """)

if __name__ == '__main__':
    unittest.main()
