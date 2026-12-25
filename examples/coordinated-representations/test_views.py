import unittest
from dataclasses import replace
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit
from xml.etree import ElementTree as ET

from app import mean_links, plot, snapshot, SVG
from model import COLLECTIONS, Domain, View, Visibility


class CoordinationTests(unittest.TestCase):
    def test_collection_rejects_ambiguous_source_ids(self):
        data = COLLECTIONS[Domain.SPECIMEN]
        first, *rest = data.sources
        for key in ("", " ", None, rest[0].key):
            message = "unique ID" if key == rest[0].key else "nonblank text ID"
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, message):
                replace(data, sources=(replace(first, key=key), *rest))

    def test_literal_source_names_survive_selection_and_deletion(self):
        data = COLLECTIONS[Domain.SPECIMEN]
        first, *rest = data.sources
        key, group = 'K&copy;<b>"', "A<B>&copy;"
        edited = replace(data, sources=(replace(first, key=key, group=group), *rest))
        with patch.dict(COLLECTIONS, {Domain.SPECIMEN: edited}):
            link = ET.fromstring(plot(View())).find(".//" + SVG + "a")
            self.assertEqual(link.findtext(SVG + "text"), key)
            query = urlsplit(link.get("href")).query
            _, page = snapshot(query)
            self.assertIn("K&amp;copy;&lt;b&gt;&quot; (visible)", page)
            self.assertIn("<td>A&lt;B&gt;&amp;copy;</td>", page)
            status, target = snapshot(query + "&delete=1")
            self.assertEqual(status, 303)
            self.assertEqual(parse_qs(urlsplit(target).query)["deleted"], [key])

    def test_each_projection_keeps_exact_source_set(self):
        for domain, collection in COLLECTIONS.items():
            rows = collection.sources
            for filtered in (False, True):
                for grouped in (False, True):
                    # Exercise every deletion subset, including empty projections.
                    for mask in range(1 << len(rows)):
                        deleted = tuple(r.key for i, r in enumerate(rows) if mask & (1 << i))
                        view = View(domain, (), deleted, filtered, grouped)
                        projected = [r for r in rows if r.key not in deleted and
                                     (not filtered or r.y >= collection.threshold)]
                        members = [[r.key for r in projected if r.group == group]
                                   for group in dict.fromkeys(r.group for r in projected)
                                   ] if grouped else [[r.key] for r in projected]
                        marks = view.marks()
                        self.assertEqual([list(m.members) for m in marks], members)
                        links = list(ET.fromstring(plot(view, marks)).iter(SVG + "a"))
                        hrefs = [a.get("href") for a in links]
                        names = [r.group if grouped else r.key for r in projected]
                        self.assertEqual([a.findtext(SVG + "text") for a in links],
                                         list(dict.fromkeys(names)))
                        self.assertEqual([parse_qs(urlsplit(href).query)["selected"]
                                          for href in hrefs], members)
                        readout = mean_links(view, marks)
                        if grouped and marks:
                            self.assertEqual([a.get("href") for a in ET.fromstring(readout).iter("a")],
                                             hrefs)
                        else:
                            self.assertEqual(readout, "")

    def test_edited_points_cannot_steal_each_others_clicks(self):
        data = COLLECTIONS[Domain.SPECIMEN]
        first, second, *rest = data.sources
        # Check both coincident centers and distinct centers closer than one radius.
        for y in (second.y, second.y - 1):
            close = replace(first, x=second.x, y=y)
            edited = replace(data, sources=(close, second, *rest))
            with self.subTest(y=y), patch.dict(COLLECTIONS, {Domain.SPECIMEN: edited}):
                _, page = snapshot("")
                self.assertIn("Plot marks overlap", page)
                self.assertNotIn("<circle", page)
                self.assertIn(">S-14</a>", page)
                self.assertIn(">S-38</a>", page)
                _, recovered = snapshot("deleted=S-14")
                self.assertIn("<circle", recovered)
                self.assertNotIn("Plot marks overlap", recovered)

    def test_adjacent_point_labels_face_away_from_each_other(self):
        data = COLLECTIONS[Domain.SPECIMEN]
        first, *rest = data.sources
        edited = replace(data, sources=(replace(first, x=6, y=76), *rest))
        with patch.dict(COLLECTIONS, {Domain.SPECIMEN: edited}):
            links = list(ET.fromstring(plot(View())).iter(SVG + "a"))
        # The circles fit, but neither label fits between their centers.
        self.assertEqual(len(links), 4)
        for link, key, side in ((links[0], "S-14", "end"), (links[1], "S-38", "start")):
            self.assertEqual(link.get("aria-label"), f"Select {key}")
            self.assertEqual(link.find(SVG + "text").get("text-anchor"), side)

    def test_threshold_trials_change_contributors_without_changing_selection(self):
        for domain, below, at, single, combined in (
            (Domain.SPECIMEN, "49", "50", 76, 63),
            (Domain.TRANSIT, "29", "30", 46, 38),
        ):
            with self.subTest(domain=domain):
                data = COLLECTIONS[domain]
                keys = tuple(row.key for row in data.sources[:2])
                original = View(domain, keys, filtered=True, grouped=True)
                low = replace(original, trial=below)
                high = replace(low, trial=at)
                self.assertEqual(low.marks()[0].members, keys[1:])
                self.assertEqual(low.marks()[0].y, single)
                self.assertEqual(high.marks()[0].members, keys)
                self.assertEqual(high.marks()[0].y, combined)
                self.assertEqual(low.selected, high.selected)
                self.assertIs(replace(high, trial="").collection, data)
                self.assertEqual(original.marks()[0].y, single)

    def test_deletion_only_retires_the_trial_for_its_own_source(self):
        for key in ("S-14", "S-38"):
            status, target = snapshot(f"selected={key}&trial=50&filtered=1&delete=1")
            self.assertEqual(status, 303)
            params = parse_qs(urlsplit(target).query)
            self.assertEqual(params["deleted"], [key])
            self.assertEqual(params.get("trial"), None if key == "S-14" else ["50"])
            self.assertEqual(snapshot(urlsplit(target).query)[0], 200)

    def test_trial_requires_one_available_value_in_the_current_collection(self):
        for query in ("trial=", "trial=50&trial=49", "trial=050", "trial=48",
                      "domain=transit&trial=50", "deleted=S-14&trial=49"):
            with self.subTest(query=query), self.assertRaises(ValueError):
                snapshot(query)

    def test_group_readout_tracks_edited_measurements(self):
        data = COLLECTIONS[Domain.SPECIMEN]
        first, *rest = data.sources
        modified = replace(data, sources=(replace(first, y=44), *rest))
        with patch.dict(COLLECTIONS, {Domain.SPECIMEN: modified}):
            _, page = snapshot("grouped=1&selected=S-14")
            self.assertIn("Intensity (44 + 76) ÷ 2 = <b>60</b>", page)
            self.assertIn("Depth (mm) 4.5", page)
            self.assertIn("Original 44", snapshot("grouped=1&trial=50")[1])
            self.assertIn("1 of 2 selected", page)
            _, filtered = snapshot("grouped=1&selected=S-14&filtered=1")
            self.assertIn("S-14 (filtered)", filtered)
            self.assertIn("Intensity <b>76</b>", filtered)
            self.assertIn("Mean intensity 60 before hiding S-14.", filtered)
            self.assertNotIn("1 of 2 selected", filtered)

    def test_transit_readout_uses_station_totals(self):
        _, page = snapshot("domain=transit&grouped=1")
        self.assertIn("Boardings (18 + 46) ÷ 2 = <b>32</b>", page)
        self.assertIn("Distance (km) 3", page)

    def test_filter_note_respects_deletions_and_hidden_groups(self):
        query = "grouped=1&filtered=1"
        _, filtered = snapshot(query)
        self.assertIn("Slide A · Mean intensity 54 before hiding S-14.", filtered)
        self.assertNotIn("Slide B · Mean intensity", filtered)
        _, transit = snapshot(query + "&domain=transit")
        self.assertIn("Coastal · Mean boardings 32 before hiding T-02.", transit)
        _, missing = snapshot(query + "&deleted=S-38")
        self.assertIn("intensity 32 before hiding S-14. No contributors remain.", missing)
        _, deleted = snapshot(query + "&deleted=S-14")
        self.assertNotIn('class="comparison"', deleted)

    def test_hidden_deleted_and_ambiguous(self):
        first, second, *_ = COLLECTIONS[Domain.SPECIMEN].sources
        view = View(selected=(first.key,))
        hidden = replace(view, filtered=True)
        self.assertEqual(hidden.visibility(first), Visibility.FILTERED)
        for invalid in (hidden, view.delete(), replace(view, selected=(first.key, second.key))):
            with self.assertRaisesRegex(ValueError, "one visible"):
                invalid.delete()
        self.assertEqual(view.delete().visibility(first), Visibility.DELETED)
        self.assertEqual(view.delete().selected, view.selected)
        self.assertEqual(view.delete().visible()[0], second)

    def test_empty_projection_keeps_selection_and_offers_recovery(self):
        query = "deleted=S-38&deleted=S-52&deleted=S-87&selected=S-14"
        _, hidden = snapshot(query + "&selected=S-38&filtered=1")
        self.assertIn("S-14 (filtered)", hidden)
        self.assertIn("S-38 (deleted)", hidden)
        self.assertIn("Choose Show all values", hidden)
        self.assertNotIn("select one visible ID", hidden)
        status, target = snapshot(query + "&delete=1")
        self.assertEqual(status, 303)
        _, empty = snapshot(urlsplit(target).query)
        self.assertIn("S-14 (deleted)", empty)
        self.assertIn("Reset the collection", empty)
        self.assertNotIn("delete=1", empty)

    def test_delete_link_matches_snapshot_guard(self):
        for query in ("", "selected=S-14&filtered=1", "selected=S-14&deleted=S-14",
                      "selected=S-14&selected=S-38&grouped=1",
                      "selected=S-14&selected=S-38&filtered=1"):
            with self.subTest(query=query):
                self.assertNotIn("delete=1", snapshot(query)[1])
                status, page = snapshot(query + "&delete=1")
                self.assertEqual(status, 200)
                self.assertIn("Choose one visible source to delete.", page)
        singleton = "selected=S-38&grouped=1&filtered=1"
        self.assertIn("delete=1", snapshot(singleton)[1])
        status, target = snapshot(singleton + "&delete=1")
        self.assertEqual(status, 303)
        self.assertEqual(parse_qs(urlsplit(target).query)["deleted"], ["S-38"])

    def test_malformed_snapshot_cannot_delete_a_hidden_row(self):
        query = "selected=S-14&filtered=1&delete=1"
        status, page = snapshot(query)
        self.assertEqual(status, 200)
        self.assertIn("Choose one visible source to delete.", page)
        for field in ("filtered=1", "grouped=2", "selected=", "deleted=",
                      "domain=specimen&domain=specimen", "delete=1", "grouped="):
            with self.subTest(field=field), self.assertRaises(ValueError):
                snapshot(query + "&" + field)

    def test_fixture_aggregation_and_domain_boundary(self):
        transit = View(Domain.TRANSIT, grouped=True)
        mean_stop = transit.marks()[0]
        self.assertEqual((mean_stop.members, mean_stop.x, mean_stop.y),
                         (("T-02", "T-19"), 3, 32))
        with self.assertRaises(ValueError):
            snapshot("domain=transit&selected=S-14")
        with self.assertRaises(ValueError):
            snapshot("selected=S-38&selected=S-38")


if __name__ == "__main__":
    unittest.main()
