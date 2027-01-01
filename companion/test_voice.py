import array
import math
import random
import unittest
from unittest import mock

import voice


def tone(seconds, level):
    """Something that goes up and down like words do."""
    count = int(seconds * voice.RATE)
    return array.array("h", (
        int(level * math.sin(index * 0.2) * max(0, math.sin(index / voice.RATE * 2 * math.pi * 3))) for index in range(count)
    ))


def steady(seconds, level):
    source = random.Random(1)
    return array.array("h", (source.randint(-level, level) for _ in range(int(seconds * voice.RATE))))


class VoiceTest(unittest.TestCase):
    def setUp(self):
        self.transcriber = voice.Transcriber("/nowhere", 1)
        self.transcriber.start = mock.Mock()
        self.transcriber.rest_later = mock.Mock()

    def heard(self, audio, answers):
        self.transcriber.ask = mock.Mock(side_effect=answers)
        with mock.patch.object(voice, "samples", return_value=audio):
            return self.transcriber.transcribe("note.m4a")

    def test_silence_and_steady_noise_never_reach_the_model(self):
        for audio in [array.array("h", bytes(6 * voice.RATE)), steady(3, 30), steady(3, 6000), array.array("h")]:
            self.assertEqual(self.heard(audio, ["Lo que inventa"]), "")
            self.transcriber.ask.assert_not_called()
        self.transcriber.start.assert_not_called()

    def test_speech_does(self):
        self.assertEqual(self.heard(tone(2, 9000), ["Hola"]), "Hola")
        self.assertEqual(self.heard(tone(2, 400), ["Bajito"]), "Bajito")

    def test_a_long_note_is_cut_at_its_pauses_and_nothing_is_lost(self):
        audio = tone(25, 9000) + array.array("h", bytes(2 * voice.RATE)) + tone(40, 9000)
        levels = voice.loudness(audio)
        cuts = [piece for piece, _ in voice.pieces(audio, levels)]
        self.assertEqual(sum(len(cut) for cut in cuts), len(audio))
        self.assertTrue(all(len(cut) <= voice.LONGEST * voice.RATE for cut in cuts))
        self.assertTrue(24.5 <= len(cuts[0]) / voice.RATE <= 26)
        self.assertEqual(self.heard(audio, ["Uno.", "Dos.", "Tres."][:len(cuts)]), " ".join(["Uno.", "Dos.", "Tres."][:len(cuts)]))

    def test_a_missing_model_is_a_failure(self):
        transcriber = voice.Transcriber("/nowhere", 1)
        self.assertFalse(transcriber.is_installed())
        with mock.patch.object(voice, "samples", return_value=tone(2, 9000)), self.assertRaises(voice.Failure):
            transcriber.transcribe("note.m4a")


if __name__ == "__main__":
    unittest.main()
