-- [helper/monkeys3] Running dust under a fleeing monkey. Trigger EXE (0x80038F00: every third game tick of the flee
-- cycles, states 3 / 8, from 0x8003C6D4; once at the alert, hop and leap starts when the tick is a multiple of 3),
-- particle kind 9 of the effect table 0x800B175C at the monkey's feet + 32 PSX (8 u). The particle script itself was
-- not decoded: look (size, colour, life, drift) is a GUESS (a small grey-brown puff).
function EFFECT:Init(data)
  local pos = data:GetOrigin()
  local em = ParticleEmitter(pos, false)
  if not em then return end
  for _ = 1, 2 do
    local p = em:Add("particle/particle_smokegrenade", pos + VectorRand() * 2)
    if p then
      p:SetVelocity(Vector(math.Rand(-8, 8), math.Rand(-8, 8), math.Rand(6, 14)))
      p:SetDieTime(math.Rand(0.4, 0.6))
      p:SetStartAlpha(110)
      p:SetEndAlpha(0)
      p:SetStartSize(3)
      p:SetEndSize(9)
      p:SetRoll(math.Rand(0, 360))
      p:SetColor(150, 135, 115)
      p:SetAirResistance(40)
    end
  end
  em:Finish()
end
function EFFECT:Think() return false end
function EFFECT:Render() end
