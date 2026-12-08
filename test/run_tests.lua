-- Bootstraps the headless environment: mock, Blizzard FrameXML, the addon; then runs test files.
mock = dofile( "test/wowmock.lua" )
local docs = dofile( "test/gen_xml.lua" )

-- templates first (UIPanelTemplates.xml, MoneyInputFrame.xml), then the real client Lua, then MailFrame.xml
mock.load_xml( { docs[ 1 ], docs[ 2 ] } )
dofile( "client-framexml/client__MoneyInputFrame.lua" )
dofile( "client-framexml/client__MailFrame.lua" )
mock.load_xml( { docs[ 3 ] } )

-- the addon, in toc order
dofile( "Trace.lua" )
dofile( "OctoMail.lua" )
dofile( "Options.lua" )
dofile( "Log.lua" )

mock.fire( "ADDON_LOADED", "OctoMail" )
mock.fire( "PLAYER_LOGIN" )
mock.fire( "PLAYER_ENTERING_WORLD" )
mock.strict()

-- minimal test framework ----------------------------------------------------------
local results = { pass = 0, fail = 0, failures = {} }
local current

function eq( a, b, label )
  if a ~= b then error( string.format( "%s: expected %s, got %s", label or "eq", tostring( b ), tostring( a ) ), 2 ) end
end
function ok( cond, label )
  if not cond then error( (label or "assertion") .. " failed", 2 ) end
end
function test( name, fn )
  current = name
  local ok_, err = pcall( fn )
  if ok_ then
    results.pass = results.pass + 1
    print( "  PASS " .. name )
  else
    results.fail = results.fail + 1
    table.insert( results.failures, name .. ": " .. tostring( err ) )
    print( "  FAIL " .. name .. "\n       " .. tostring( err ) )
  end
end

local files = { "test/test_octomail.lua" }
if arg and arg[ 1 ] then files = { arg[ 1 ] } end
for _, f in ipairs( files ) do
  print( "== " .. f )
  dofile( f )
end

print( string.format( "\n%d passed, %d failed", results.pass, results.fail ) )
if table.getn( mock.violations ) > 0 then
  print( "API violations recorded:" )
  for _, v in ipairs( mock.violations ) do print( "  " .. v ) end
end
local um = {}
for k, v in pairs( mock.unmodelled ) do table.insert( um, k .. "=" .. v ) end
table.sort( um )
if table.getn( um ) > 0 then print( "unmodelled methods/templates (no-ops): " .. table.concat( um, " " ) ) end
if results.fail > 0 or table.getn( mock.violations ) > 0 then os.exit( 1 ) end
