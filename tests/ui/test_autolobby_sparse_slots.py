"""Exercise the actual autolobby methods with non-contiguous map start spots."""
from pathlib import Path
import re
import unittest

from lupa.lua51 import LuaRuntime

ROOT = Path(__file__).resolve().parents[2]
LOBBY = ROOT / 'lua/ui/lobby/autolobby'


class SparseAutolobbyTest(unittest.TestCase):
    def setUp(self):
        self.lua = LuaRuntime(unpack_returned_tuples=True)
        self.lua.execute("""
            function LOG(...) end
            function GetSystemTimeSeconds() return 7 end
            function methodTable() return {} end
            function DecodeExpectedPlayerName(name) return name end
            function table.deepcopy(value)
                if type(value) ~= 'table' then return value end
                local copy = {}
                for key, child in pairs(value) do copy[key] = table.deepcopy(child) end
                return copy
            end
            players = {
                [4] = {StartSpot = 4, OwnerID = 'alice', PlayerName = 'Alice', Team = 2},
                [6] = {StartSpot = 6, OwnerID = 'bob', PlayerName = 'Bob', Team = 3},
            }
        """)

    def method(self, file, name):
        text = (LOBBY / file).read_text(encoding='utf8')
        match = re.search(r'^    ' + name + r' = function\((.*?)\)\n(.*?)^    end,', text, re.M | re.S)
        self.assertIsNotNone(match)
        body = match[2].replace('!=', '~=')
        # FA Lua permits generic iteration over a table without pairs().
        body = re.sub(r'for ([\w, ]+) in ([\w.]+) do', r'for \1 in pairs(\2) do', body)
        return self.lua.eval('function(' + match[1] + ')\n' + body + '\nend')

    def test_connections_ownership_and_statuses_preserve_spots(self):
        self.lua.globals().controller = self.lua.table_from({'PlayerOptions': self.lua.globals().players, 'PlayerCount': 2})
        controller = self.lua.globals().controller
        for name in ('PeerIdToIndex', 'CreateOwnershipMatrix', 'CreateConnectionsMatrix', 'CreateConnectionStatuses'):
            controller[name] = self.method('AutolobbyController.lua', name)
        self.lua.execute("""
            function controller:DebugWarn(...) error('unexpected warning') end
            assert(controller:PeerIdToIndex(players, 'bob') == 6)
            local owned = controller:CreateOwnershipMatrix(2, 6)
            assert(owned[4][4] == false and owned[6][6] == true)
            assert(owned[4][6] and owned[6][4] and owned[1] == nil)
            local links = controller:CreateConnectionsMatrix(players, {alice={'bob'}})
            assert(links[4][6] and links[6][4])
            local statuses = controller:CreateConnectionStatuses(players, {alice='Ready', bob='Joining'})
            assert(statuses[4] == 'Ready' and statuses[6] == 'Joining')
        """)

    def test_autohost_detection_does_not_require_slot_one(self):
        self.lua.execute("""
            function TrashBag() return {} end
            init = {
                GetCommandLineArgumentNumber=function(self,key,default) return default end,
                CreateLocalGameOptions=function() return {GAFExpectedPlayer4='Alice'} end,
                CreateExpectedPlayers=function() return players end,
            }
        """)
        self.method('AutolobbyController.lua', '__init')(self.lua.globals().init)
        self.assertTrue(self.lua.globals().init.IsGafAutohost)
        self.assertEqual(90, self.lua.globals().init.ConnectionTimeoutSeconds)
        self.assertEqual('fixed', self.lua.globals().init.GameOptions.TeamSpawn)

    def test_matrix_rows_map_to_sparse_slots(self):
        self.lua.execute("""
            matrix = {NameLabels={}, Elements={}}
            for row=1,2 do
                matrix.NameLabels[row] = {
                    SetText=function(self,text) self.text=text end,
                    Show=function(self) self.shown=true end,
                    Hide=function(self) self.shown=false end,
                }
                matrix.Elements[row] = {}
                for col=1,2 do
                    matrix.Elements[row][col] = {
                        SetOwnership=function(self,x) self.owned=x end,
                        SetConnected=function(self,x) self.connected=x end,
                        SetStatus=function(self,x) self.status=x end,
                        SetIsAliveTimestamp=function(self,x) self.alive=x end,
                    }
                end
            end
            matrix.PlayerCount=2
        """)
        for name in ('UpdatePlayerNames', 'UpdateOwnership', 'UpdateConnections', 'UpdateStatuses', 'UpdateIsAliveTimestamp'):
            self.lua.globals().matrix[name] = self.method('AutolobbyConnectionMatrix.lua', name)
        self.lua.execute("""
            matrix:UpdatePlayerNames(players)
            assert(matrix.NameLabels[1].text=='Alice' and matrix.NameLabels[2].text=='Bob')
            matrix:UpdateOwnership({[4]={[6]=true}, [6]={[4]=false}})
            matrix:UpdateConnections({[4]={[6]=true}, [6]={[4]=true}})
            matrix:UpdateStatuses({[6]='Ready'})
            matrix:UpdateIsAliveTimestamp(6)
            assert(matrix.Elements[1][2].owned and matrix.Elements[1][2].connected)
            assert(matrix.Elements[2][1].owned==false)
            assert(matrix.Elements[2][2].status=='Ready' and matrix.Elements[2][2].alive==7)
        """)

    def test_server_bootstrap_works_without_command_line_metadata(self):
        self.lua.execute("""
            function TrashBag() return {} end
            ServerLobbySession = true
            ServerLobbyUid = 102
            ServerLobbyConfig = {
                PlayerOptions={
                    [4]={Human=true,OwnerID='101',PlayerName='Alice',StartSpot=4,Team=2,Faction=1,PL=1800},
                    [6]={Human=true,OwnerID='102',PlayerName='Bob',StartSpot=6,Team=3,Faction=2,PL=1100},
                },
                GameOptions={TeamSpawn='fixed', Ratings={Alice=1800,Bob=1100},UnitCap='1500'},
            }
            server = {
                GetCommandLineArgumentNumber=function(self,key,default) return default end,
                GetCommandLineArgumentArray=function() error('Server lobby must not need Java game-options args') end,
            }
        """)
        server = self.lua.globals().server
        for name in ('CreateExpectedPlayers', 'CreateLocalGameOptions', 'CreateLocalPlayer'):
            server[name] = self.method('AutolobbyController.lua', name)
        self.method('AutolobbyController.lua', '__init')(server)
        self.lua.execute("""
            assert(server.PlayerCount==2 and server.IsGafAutohost)
            assert(server.GameOptions.Ratings.Bob==1100)
            assert(server.PlayerOptions[4].Expected and server.PlayerOptions[6].Expected)
            assert(server.PlayerOptions[6].OwnerID==nil)
            local own=server:CreateLocalPlayer()
            assert(own.PlayerName=='Bob' and own.StartSpot==6 and own.Team==3 and own.Faction==2 and own.PL==1100)
            own.StartSpot=1
            assert(ServerLobbyConfig.PlayerOptions[6].StartSpot==6, 'Bootstrap must remain immutable for rejoin')
        """)

    def test_expected_roster_keeps_gaps_in_non_server_launches(self):
        self.lua.execute("""
            supplied = {GAFExpectedPlayer4='Alice',GAFExpectedTeam4='2',
                GAFExpectedPlayer6='Bob',GAFExpectedTeam6='3',GAFExpectedFaction6='2'}
        """)
        result = self.method('AutolobbyController.lua', 'CreateExpectedPlayers')(
            self.lua.table_from({'PlayerCount': 2}), self.lua.globals().supplied)
        self.assertEqual('Bob', result[6].PlayerName)
        self.assertEqual(2, result[6].Faction)
        self.assertIsNone(self.lua.globals().supplied.GAFExpectedPlayer6)

    def test_both_teams_display_even_without_slot_one(self):
        self.lua.execute("""
            function row() return {
                UpdatePlayer=function(self,p) self.player=p end,
                UpdateStatus=function(self,s) self.status=s end,
            } end
            teams = {LeftRows={row()}, RightRows={row()}, MaxRows=1,
                Statuses={[4]='Ready', [6]='Joining'},
                ResetRows=function() end, Show=function(self) self.shown=true end}
        """)
        self.lua.globals().teams.UpdatePlayers = self.method('AutolobbyTeamDisplay.lua', 'UpdatePlayers')
        self.lua.execute("""
            teams:UpdatePlayers(players)
            assert(teams.LeftRows[1].player.PlayerName=='Alice')
            assert(teams.RightRows[1].player.PlayerName=='Bob')
            assert(teams.LeftRows[1].status=='Ready' and teams.RightRows[1].status=='Joining')
        """)


if __name__ == '__main__':
    unittest.main()
