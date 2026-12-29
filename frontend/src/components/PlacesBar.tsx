interface PlacesBarProps {
  year: number;
  places: string[];
  onSelectPlace: (place: string) => void;
}

export function PlacesBar({ year, places, onSelectPlace }: PlacesBarProps) {
  if (!places.length) return null;
  return (
    <>
      <datalist id="allPlacesDatalist">
        {places.map((p) => (
          <option key={p} value={p} />
        ))}
      </datalist>
      <section className="hero-places" id="placesBar">
        <span>📍 {year} 足迹与主题：</span>
        {places.map((p) => (
          <button
            key={p}
            type="button"
            className="place-chip"
            onClick={() => onSelectPlace(p)}
          >
            {p}
          </button>
        ))}
        <button type="button" className="place-chip" onClick={() => onSelectPlace('')}>
          全部清除
        </button>
      </section>
    </>
  );
}
