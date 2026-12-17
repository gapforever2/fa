"""Run the autolobby player and match rating paths with Lua 5.1."""
from pathlib import Path
import re
import unittest

from lupa.lua51 import LuaRuntime


class AutolobbyRatingTest(unittest.TestCase):
    def test_rating_is_independent_of_game_count(self):
        root = Path(__file__).resolve().parents[2]
        source = (root / 'lua/ui/lobby/autolobby/AutolobbyController.lua').read_text(encoding='utf8')
        lua = LuaRuntime()
        for name in ('CreateLocalPlayer', 'CreateRatingsTable'):
            method = re.search(r'^    ' + name + r' = function\(.*?^    end,', source, re.M | re.S)
            self.assertIsNotNone(method)
            lua.execute(method.group()[:-1].replace('!=', '~='))
        lua.execute("""
            function import() return {Factions = function() end} end
            function HasCommandLineArg() return false end
            function GetCommandLineArg() return {} end
            function repr() return '' end
            function LOG() end
            local args = {['/mean']=2313.75, ['/deviation']=100.33, ['/color']=1}
            local lobby = {LocalPlayerName='Test'}
            function lobby:GetCommandLineArgumentNumber(key, fallback) return args[key] or fallback end
            function lobby:GetCommandLineArgumentString(key, fallback) return fallback end
            for _, games in ipairs({0, 1, 7, 9, 10, 11}) do
                args['/numgames'] = games
                local player = CreateLocalPlayer(lobby)
                assert(player.NG == games and player.PL == 2012)
                local ratings = CreateRatingsTable(lobby, {
                    [2] = player,
                    [5] = {Human=true, PlayerName='Other', NG=3, PL=-75},
                    [6] = {Human=false, PlayerName='Bot', PL=500},
                })
                assert(ratings.Test == 2012 and ratings.Other == -75 and ratings.Bot == nil)
            end
        """)


if __name__ == '__main__':
    unittest.main()
