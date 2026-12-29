const fs = require("node:fs");
const { layers, namedFlavor } = require(require("node:path").resolve(process.argv[2]));
const theme = process.argv[4] || "light";

const style = {
    version: 8,
    name: "界图离线地图",
    sources: {
        protomaps: {
            type: "vector",
            url: "__LOCAL_PMTILES__",
            attribution: "© OpenStreetMap contributors · Protomaps"
        }
    },
    glyphs: "asset://maps/fonts/{fontstack}/{range}.pbf",
    sprite: "asset://maps/sprites/" + theme,
    layers: layers("protomaps", namedFlavor(theme), { lang: "zh-Hans" })
};

// JieTu draws its own administrative boundaries over the same WGS 84 camera.
// Country / regional rank and boundaries must not leak back from the tile provider.
style.layers = style.layers.filter(layer => layer["source-layer"] !== "boundaries" &&
    !["places_country", "places_region"].includes(layer.id));
if (theme === "white") {
    style.layers = style.layers.filter(layer => !["pois", "buildings"].includes(layer["source-layer"]));
}
fs.writeFileSync(process.argv[3], JSON.stringify(style));
