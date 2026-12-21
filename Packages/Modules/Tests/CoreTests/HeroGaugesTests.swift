import Core
import Testing

@Suite struct HeroGaugesTests {
    @Test func startsWithTheSystemFour() {
        #expect(HeroGauges().keys == ["cpu", "memory", "temp", "load"])
    }

    @Test func swapLoadForADrive() {
        var gauges = HeroGauges()
        gauges.toggle("load")
        gauges.toggle(HeroGauges.diskKey("media"))
        #expect(gauges.keys == ["cpu", "memory", "temp", "disk:media"])
    }

    @Test func atMostFour() {
        var gauges = HeroGauges()
        gauges.toggle(HeroGauges.diskKey("Root"))
        #expect(gauges.keys == HeroGauges().keys)
        #expect(!gauges.canAdd)
    }

    @Test func keepsAtLeastOne() {
        var gauges = HeroGauges()
        for key in ["memory", "temp", "load", "cpu"] { gauges.toggle(key) }
        #expect(gauges.keys == ["cpu"])
    }

    @Test func shownSkipsMissing() {
        var gauges = HeroGauges()
        gauges.toggle("load")
        gauges.toggle("disk:gone")
        #expect(gauges.shown(available: ["cpu", "memory", "load"]) == ["cpu", "memory"])
    }

    @Test func survivesBeingSaved() {
        var gauges = HeroGauges()
        gauges.toggle("temp")
        #expect(HeroGauges(rawValue: gauges.rawValue) == gauges)
        #expect(HeroGauges(rawValue: "nonsense") == nil)
    }

    @Test func keepDropsGaugesThisMachineLacks() {
        var gauges = HeroGauges()
        gauges.keep(available: ["cpu", "memory", "load", "disk:Root"])
        #expect(gauges.keys == ["cpu", "memory", "load"])
        #expect(gauges.canAdd)
        gauges.keep(available: [])
        #expect(gauges.keys == ["cpu", "memory", "load"])
    }
}
