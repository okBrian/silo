from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import slurm_make_config
import compare_local_pilot

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "replication" / "experiments"))
import run


class SlurmConfigTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        for cpu, core in ((1, 0), (4, 0), (5, 1), (7, 2)):
            directory = self.root / f"cpu{cpu}"
            (directory / "topology").mkdir(parents=True)
            (directory / "topology/physical_package_id").write_text("0")
            (directory / "topology/core_id").write_text(str(core))
            (directory / "node0").touch()

    def test_selects_distinct_cores_and_builds_runner_config(self):
        selected = slurm_make_config.select_cpus([1, 4, 5, 7], 2, self.root)
        self.assertEqual(selected["producer_cpu"], 1)
        self.assertEqual(selected["worker_cpus"], [5, 7])
        self.assertEqual(selected["numa_node"], 0)
        config = slurm_make_config.make_config(selected, 2, 3, 30, 5, 30, 64)
        with patch.object(run.shutil, "which", return_value="/usr/bin/numactl"):
            run.validate(config, [1, 4, 5, 7])
        self.assertEqual([variant["policy"] for variant in config["variants"]],
                         ["wait", "cooperative", "linux-signal"])
        self.assertTrue(all(variant["warehouses"] == 2 for variant in config["variants"]))

    def test_rejects_allocation_with_too_few_physical_cores(self):
        with self.assertRaisesRegex(ValueError, "distinct physical cores"):
            slurm_make_config.select_cpus([1, 4, 5, 7], 3, self.root)

    def test_q2_input_sequences_are_compared_per_worker(self):
        records = self.root / "records.tsv"
        records.write_text(
            "phase\tpriority\tworker\trequest_id\tscheduled_ns\tbatch_id\ttype\thome_warehouse\tinput_seed\n"
            "measurement\thigh\t0\t1\t100\t1\tNewOrder\t1\t90\n"
            "measurement\tlow\t1\t2\t110\t0\tQ2\t2\t21\n"
            "measurement\tlow\t0\t3\t120\t0\tQ2\t1\t11\n"
            "measurement\tlow\t1\t4\t130\t0\tQ2\t2\t22\n"
            "measurement\tlow\t0\t5\t140\t0\tQ2\t1\t12\n")
        result = compare_local_pilot.input_sequences(records)["measurement"]
        self.assertEqual(result["low_seeds"], {"0": ["11", "12"], "1": ["21", "22"]})


if __name__ == "__main__":
    unittest.main()
