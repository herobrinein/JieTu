const geodesic = globalThis.geodesic.Geodesic;
const earth = geodesic.WGS84;
export const defaultRulerWidth = 96 / 2.54;

export function distanceBetween(a, b) {
  return earth.Inverse(a.lat, a.lng, b.lat, b.lng).s12;
}

export function measureLine(a, b) {
  const line = earth.InverseLine(a.lat, a.lng, b.lat, b.lng);
  const meters = line.s13;
  const segments = Math.max(1, Math.ceil(meters / 65000));
  const coordinates = Array.from({length:segments + 1}, (_, index) => {
    const point = line.Position(meters * index / segments, geodesic.STANDARD | geodesic.LONG_UNROLL);
    return [point.lon2, point.lat2];
  });
  return {meters, coordinates};
}

export function distanceText(meters) {
  const kilometers = meters >= 1000;
  const value = kilometers ? meters / 1000 : meters;
  const decimals = value < 10 ? 2 : value < 100 ? 1 : 0;
  return `${value.toLocaleString('zh-CN',{maximumFractionDigits:decimals})} ${kilometers ? '公里' : '米'}`;
}
