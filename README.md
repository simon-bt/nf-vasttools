# nf-vasttools

[![Nextflow](https://img.shields.io/badge/nextflow-%E2%89%A525.10.0-23aa62.svg)](https://www.nextflow.io/)
[![Nextflow strict syntax](https://img.shields.io/badge/syntax-strict%20(v2)-23aa62.svg)](https://www.nextflow.io/docs/latest/strict-syntax.html)
[![run with docker](https://img.shields.io/badge/run%20with-docker-0db7ed?labelColor=000000&logo=docker)](https://www.docker.com/)
[![run with singularity](https://img.shields.io/badge/run%20with-singularity-1d355c.svg?labelColor=000000)](https://sylabs.io/docs/)
[![Launch on Seqera Platform](https://img.shields.io/badge/Launch%20%F0%9F%9A%80-Seqera%20Platform-%234256e7)](https://cloud.seqera.io/launch?pipeline=https://github.com/simon-bt/nf-vasttools)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

## Introduction

**nf-vasttools** is a bioinformatics pipeline for the quantification and comparison of **alternative splicing** from RNA-seq data using [vast-tools](https://github.com/vastgroup/vast-tools). It takes a samplesheet of FASTQ files and a list of condition contrasts, performs read QC and trimming, aligns each sample against a [VastDB](https://vastdb.crg.eu/) reference, optionally pools technical replicates / sequencing lanes, builds a single PSI (percent spliced-in) inclusion table across all samples, and runs per-contrast differential splicing comparisons.

All event types quantified by vast-tools are supported: cassette exons (including microexons), alternative 5′ and 3′ splice sites, and intron retention. Gene expression (cRPKM) can optionally be quantified in the same run.

The pipeline is built with [Nextflow](https://www.nextflow.io) DSL2 using the strict syntax, a typed `params` block and the workflow `output` block. Read QC steps reuse [nf-core/modules](https://github.com/nf-core/modules); every process runs in a pinned container, so results are portable and reproducible across laptops, HPC clusters and the cloud.

## Pipeline summary

```mermaid
flowchart TD
    A[samplesheet.csv] --> B[FastQC]
    A --> C[Trim Galore!]
    D[(VastDB<br/>--vastdb / --vastdb_url)] --> E
    C --> E[vast-tools align<br/>per sample]
    E --> F{--merge_samples}
    F -- merge_group --> G[vast-tools merge]
    F -- no group --> H
    G --> H[vast-tools combine<br/>INCLUSION_LEVELS_FULL table]
    H --> I[vast-tools compare<br/>per contrast]
    J[contrasts.csv] --> I
    B --> K[MultiQC]
    C --> K
```

1. **Reference preparation**: use a local VastDB directory (`--vastdb`) or download and unpack a VastDB tarball (`--vastdb_url`) once per run
2. **Raw read QC** ([`FastQC`](https://www.bioinformatics.babraham.ac.uk/projects/fastqc/))
3. **Adapter and quality trimming** ([`Trim Galore!`](https://www.bioinformatics.babraham.ac.uk/projects/trim_galore/))
4. **Alignment and event scoring**: per-sample alignment to the VastDB and splicing-event quantification (`vast-tools align`), optionally with gene expression (`--expr`)
5. **Sample merging** _(optional)_: pool samples that share a `merge_group` (e.g. lanes or technical replicates) before combining (`vast-tools merge`)
6. **Inclusion table**: combine all (merged) samples into a single PSI table, plus cRPKM/TPM/count tables when expression is enabled (`vast-tools combine`)
7. **Differential splicing**: one thresholded ΔPSI comparison per contrast (`vast-tools compare`)
8. **QC report**: aggregate FastQC and Trim Galore! reports ([`MultiQC`](http://multiqc.info/))
9. **Software versions**: collected from every process into `pipeline_info/software_versions.yml`

> [!NOTE]
> A `vast-tools diff` module (Bayesian differential splicing) is included in `modules/local/vasttools/diff` but is **currently disabled** in the `DIFFERENTIAL_SPLICING` subworkflow. So `--diff_args` has no effect for now.

## Usage

> [!NOTE]
> If you are new to Nextflow, see [this page](https://www.nextflow.io/docs/latest/install.html) for how to set it up. Make sure to [test your setup](#testing) with `-profile test` before running the workflow on actual data.

### Requirements

- [Nextflow](https://www.nextflow.io/) `>=25.10.0` (the pipeline uses typed parameters and workflow outputs; `26.04+` is recommended, as strict syntax is the default there)
- One of [Docker](https://docs.docker.com/engine/installation/), [Singularity](https://www.sylabs.io/guides/3.0/user-guide/) / [Apptainer](https://apptainer.org/), or [Wave](https://seqera.io/wave/)
- Enough disk space for the VastDB reference (the human `hs2` library takes several GB once unpacked) and about 32 GB RAM per `vast-tools align` task

### Samplesheet

First, prepare a samplesheet with your input data that looks as follows:

`samplesheet.csv`:

```csv
sample,fastq_1,fastq_2,condition,merge_group
ctrl_rep1_L1,reads/ctrl_rep1_L1_R1.fastq.gz,reads/ctrl_rep1_L1_R2.fastq.gz,control,ctrl_rep1
ctrl_rep1_L2,reads/ctrl_rep1_L2_R1.fastq.gz,reads/ctrl_rep1_L2_R2.fastq.gz,control,ctrl_rep1
ctrl_rep2,reads/ctrl_rep2_R1.fastq.gz,reads/ctrl_rep2_R2.fastq.gz,control,
treat_rep1,reads/treat_rep1_R1.fastq.gz,reads/treat_rep1_R2.fastq.gz,treated,
treat_rep2,reads/treat_rep2_R1.fastq.gz,reads/treat_rep2_R2.fastq.gz,treated,
```

Each row is a single-end FASTQ or a paired-end FASTQ pair. The samplesheet is validated with [nf-schema](https://nextflow-io.github.io/nf-schema/) against [`assets/schema_input.json`](assets/schema_input.json).

| Column        | Required | Description |
| ------------- | :------: | ----------- |
| `sample`      | yes | Unique sample name. Must not contain spaces or dots, because vast-tools uses the text before the first `.` as the sample name. |
| `fastq_1`     | yes | Path to the gzipped FASTQ file for read 1 (`.fastq.gz` or `.fq.gz`). |
| `fastq_2`     | no  | Path to the gzipped FASTQ file for read 2. Leave empty for single-end data. |
| `condition`   | yes | Biological condition label (no spaces). Used to build the groups for `vast-tools compare`. |
| `merge_group` | no  | Samples that share a `merge_group` are pooled with `vast-tools merge` when `--merge_samples true` (default). All samples in a group must share one `condition`, and the group name must differ from its sample names. |

> [!TIP]
> Use `merge_group` to pool sequencing lanes or technical replicates of the same library. When merging is on, the **merged groups** (not the individual subsamples) go into `combine` and `compare`. Samples without a `merge_group` are kept as they are.

### Contrasts

Comparisons are defined in a second CSV file, validated against [`assets/schema_contrasts.json`](assets/schema_contrasts.json):

`contrasts.csv`:

```csv
contrast,control,comparison_name
treated,control,treated_vs_control
knockdown,control,knockdown_vs_control
```

| Column            | Description |
| ----------------- | ----------- |
| `contrast`        | Samplesheet `condition` used as group **B** in `vast-tools compare`. |
| `control`         | Samplesheet `condition` used as group **A** in `vast-tools compare`. |
| `comparison_name` | Unique name for the comparison, used as the output sub-directory (letters, digits, `_`, `.`, `-`). |

ΔPSI is reported as **contrast − control**. Every condition named in the contrasts file must exist in the samplesheet, and `contrast` and `control` must differ. Set `contrasts: null` in a params file to skip the comparison step.

### Running the pipeline

Now, you can run the pipeline using:

```bash
nextflow run simon-bt/nf-vasttools \
   -profile docker \
   --input samplesheet.csv \
   --contrasts contrasts.csv \
   --genome hg38 \
   --outdir results
```

By default the pipeline downloads the human VastDB (`vastdb.hs2.23.06.20`) from [vastdb.crg.eu](https://vastdb.crg.eu/libs/). The downloaded reference is published to `<outdir>/reference/VASTDB`, so later runs can skip the download:

```bash
nextflow run simon-bt/nf-vasttools \
   -profile docker \
   --input samplesheet.csv \
   --contrasts contrasts.csv \
   --vastdb results/reference/VASTDB \
   --outdir results_run2
```

For other species, set `--genome` to the matching vast-tools species key **and** point `--vastdb_url` (or `--vastdb`) at the matching VastDB library. For example, for mouse:

```bash
nextflow run simon-bt/nf-vasttools \
   -profile docker \
   --input samplesheet.csv \
   --genome mm10 \
   --vastdb_url https://vastdb.crg.eu/libs/<mouse_vastdb_library>.tar.gz \
   --outdir results
```

> [!WARNING]
> Provide pipeline parameters through the CLI or the Nextflow `-params-file` option. Custom config files, including those passed with the `-c` Nextflow option, can set any configuration _**except parameters**_; see the [docs](https://www.nextflow.io/docs/latest/config.html).

A `params.yaml` version of the first example, with expression quantification and stricter compare thresholds:

```yaml
input: 'samplesheet.csv'
contrasts: 'contrasts.csv'
genome: 'hg38'
outdir: 'results'
quantify_expression: true
compare_args: '--min_dPSI 15 --min_range 5 --GO --plot_PSI'
```

```bash
nextflow run simon-bt/nf-vasttools -profile docker -params-file params.yaml
```

### Profiles

| Profile       | Description |
| ------------- | ----------- |
| `docker`      | Run every process in Docker (as the current user). |
| `singularity` | Run every process with Singularity/Apptainer (auto-mounts enabled). |
| `wave`        | Use [Wave](https://seqera.io/wave/) containers with Docker. |
| `slurm`       | Submit tasks to SLURM (`queueSize = 15`). **Set `process.queue` in `nextflow.config` first.** |
| `test`        | Small bundled test dataset (see [Testing](#testing)). |

Profiles can be combined, e.g. `-profile singularity,slurm`.

### Testing

A minimal test dataset is bundled in [`tests/data`](tests/data): 8 paired-end samples, 3 conditions, 2 merge groups and 2 contrasts. The test profile is meant to run in **stub mode**, which exercises the full channel logic (VastDB download, merging, combine and compare) without real alignment:

```bash
nextflow run . -profile test,docker -stub
```

Results are written to `results_test/`.

## Pipeline parameters

All parameters are described in [`nextflow_schema.json`](nextflow_schema.json) and validated at start-up.

### Input/output options

| Parameter            | Default           | Description |
| -------------------- | ----------------- | ----------- |
| `--input`            | `samplesheet.csv` | Samplesheet CSV (see [Samplesheet](#samplesheet)). |
| `--outdir`           | `results`         | Output directory where results are published. |
| `--publish_dir_mode` | `copy`            | How files are published: `symlink`, `rellink`, `link`, `copy`, `copyNoFollow` or `move`. |

### Reference data (VastDB)

| Parameter      | Default | Description |
| -------------- | ------- | ----------- |
| `--genome`     | `hg38`  | vast-tools species/assembly key passed as `-sp` (e.g. `hg38`, `hg19`, `mm10`, `mm9`, `dre`, `bta`, `gga`). |
| `--vastdb`     | –       | Path to a local VastDB directory. Takes priority over `--vastdb_url`. |
| `--vastdb_url` | `https://vastdb.crg.eu/libs/vastdb.hs2.23.06.20.tar.gz` | URL of a VastDB tarball, downloaded when no `--vastdb` is given. |

### Read QC

| Parameter         | Default | Description |
| ----------------- | ------- | ----------- |
| `--skip_qc`       | `false` | Skip FastQC on raw reads. |
| `--skip_trimming` | `false` | Skip Trim Galore! and align the raw reads. |
| `--save_trimmed`  | `false` | Publish trimmed FASTQ files to `<outdir>/trimgalore/fastq`. No effect with `--skip_trimming`. |

### Sample merging and expression

| Parameter               | Default | Description |
| ----------------------- | ------- | ----------- |
| `--merge_samples`       | `true`  | Pool samples that share a samplesheet `merge_group` with `vast-tools merge` before `combine`. |
| `--quantify_expression` | `false` | Also quantify gene expression (cRPKM) with `vast-tools align --expr`. cRPKMs are merged with `merge --expr` and tabulated by `combine`. Needs a VastDB with `EXPRESSION/` effective-length files. |

### Comparisons

| Parameter     | Default         | Description |
| ------------- | --------------- | ----------- |
| `--contrasts` | `contrasts.csv` | Contrasts CSV (see [Contrasts](#contrasts)). If null, `vast-tools compare` is skipped. |

### Extra tool arguments

Extra command-line arguments can be passed to each tool. They are injected through `ext.args` in [`conf/modules.config`](conf/modules.config).

| Parameter           | Default | Example |
| ------------------- | ------- | ------- |
| `--fastqc_args`     | `''`    | `'--nogroup'` |
| `--trimgalore_args` | `''`    | `'--quality 20 --length 50'` |
| `--align_args`      | `''`    | `'--IR_version 2'` (use `--quantify_expression` instead of `--expr`) |
| `--merge_args`      | `''`    | `'--IR_version 2'` (keep consistent with align) |
| `--combine_args`    | `''`    | `'--IR_version 2'` |
| `--compare_args`    | `'--min_dPSI 10 --min_range 5 --print_dPSI'` | `'--min_dPSI 15 --min_range 5 --GO --plot_PSI'` |
| `--diff_args`       | `''`    | `'--minReads 10 --prob 0.95 --minDiff 0.1'` _(diff currently disabled)_ |
| `--multiqc_args`    | `''`    | `'--title "My project"'` |

> [!IMPORTANT]
> If you use a non-default intron-retention mode, pass the same `--IR_version` to `align`, `merge` and `combine` so the intermediate files stay consistent.

## Pipeline output

Results are published to `--outdir` by the Nextflow workflow `output` block:

```
results/
├── reference/
│   └── VASTDB/<species>/            # only when downloaded via --vastdb_url; reuse with --vastdb results/reference/VASTDB
├── fastqc/                          # FastQC HTML reports and zip archives (raw reads)
├── trimgalore/                      # Trim Galore! trimming reports
│   └── fastq/                       # trimmed FASTQs (only with --save_trimmed)
├── align/
│   └── <sample>/
│       ├── to_combine/              # per-sample vast-tools align outputs (*.eej2, *.exskX, *.micX, *.MULTI3X, *.IR2, ...)
│       └── expr_out/                # <sample>.cRPKM (only with --quantify_expression)
├── merge/
│   └── vast_out/
│       ├── to_combine/              # merged <merge_group>.* files (only with --merge_samples and merge groups)
│       └── expr_out/                # merged <merge_group>.cRPKM
├── combine/
│   └── vast_out/
│       ├── INCLUSION_LEVELS_FULL-<genome>-<N>.tab   # PSI table for all (merged) samples
│       └── cRPKM-<genome>-<N>.tab, TPM*, COUNTS*     # expression tables (only with --quantify_expression)
├── compare/
│   └── <comparison_name>/
│       └── DiffAS-*.tab             # events passing the ΔPSI thresholds (+ optional GO/plot outputs)
├── multiqc/
│   ├── multiqc_report.html
│   └── multiqc_data/
└── pipeline_info/
    ├── software_versions.yml
    ├── report_*.html, timeline_*.html
    ├── execution_trace_*.txt
    └── pipeline_dag_*.html
```

### Key output files

- **`combine/vast_out/INCLUSION_LEVELS_FULL-<genome>-<N>.tab`**: the main result. It has one row per alternative splicing event, with a PSI value and a quality-score column for every sample. See the [vast-tools documentation](https://github.com/vastgroup/vast-tools) for the column format.
- **`compare/<comparison_name>/DiffAS-*.tab`**: events differentially spliced between `contrast` (B) and `control` (A) according to the `--compare_args` thresholds (by default |ΔPSI| ≥ 10 and a minimum range of 5 between groups).
- **`multiqc/multiqc_report.html`**: a single HTML report that summarises read quality and trimming across all samples.

## Resource requirements

Default resources per process label are defined in [`conf/base.config`](conf/base.config). A task that fails with an out-of-memory or termination exit code (130–145, 104) is retried once with doubled resources.

| Label            | CPUs | Memory | Time | Used by |
| ---------------- | ---: | -----: | ---: | ------- |
| `process_single` | 1 | 6 GB  | 4 h  | `vast-tools compare`, VastDB download |
| `process_low`    | 2 | 12 GB | 4 h  | – |
| `process_medium` | 4 | 8 GB  | 12 h | `vast-tools merge`, `vast-tools combine` |
| `process_high`   | 4 | 32 GB | 24 h | `vast-tools align` |

Override them with a custom config passed with `-c`, for example:

```groovy
process {
    withName: 'VASTTOOLS_ALIGN' {
        cpus   = 8
        memory = 48.GB
    }
}
```

## Software

| Tool         | Version | Container |
| ------------ | ------- | --------- |
| vast-tools   | 2.5.1   | `docker.io/vastgroup/vast-tools:v2.5.1` |
| FastQC       | 0.13.0  | `community.wave.seqera.io/library/fastqc:0.13.0--b342db7b694c9af4` |
| Trim Galore! | 2.3.0   | `community.wave.seqera.io/library/trim-galore:2.3.0--6a38a479b4972363` |
| MultiQC      | 1.35    | `community.wave.seqera.io/library/multiqc:1.35--c17fb751507e9dfc` |

## Repository structure

```
nf-vasttools/
├── main.nf                    # entry workflow, typed params and output block
├── nextflow.config            # config-level params, profiles, run reports
├── nextflow_schema.json       # parameter schema (nf-schema)
├── assets/                    # samplesheet and contrasts schemas
├── conf/                      # base resources, per-module ext.args, test profile
├── modules/
│   ├── local/vasttools/       # getdb, align, merge, combine, compare, diff
│   └── nf-core/               # fastqc, trimgalore, multiqc
├── subworkflows/local/        # PREPARE_VASTDB, READ_QC, ALIGN_READS, MERGE_SAMPLES,
│                              # QUANTIFY_SPLICING, DIFFERENTIAL_SPLICING
└── tests/data/                # bundled test samplesheet, contrasts and reads
```

## Credits

nf-vasttools was written by Simon BT ([@simon-bt](https://github.com/simon-bt)).

The pipeline wraps [vast-tools](https://github.com/vastgroup/vast-tools), developed by the Irimia lab (CRG) and the Blencowe lab (University of Toronto), and reuses modules from the [nf-core](https://nf-co.re) community.

## Contributions and Support

To contribute to this pipeline, please open an issue or a pull request on [GitHub](https://github.com/simon-bt/nf-vasttools). Before submitting, please run:

```bash
nextflow lint .
nextflow run . -profile test,docker -stub
```

## Citations

If you use nf-vasttools for your analysis, please cite the tools it relies on:

- **vast-tools / VastDB**

  > Tapial J, Ha KCH, Sterne-Weiler T, et al. An atlas of alternative splicing profiles and functional associations reveals new regulatory programs and genes that simultaneously express multiple major isoforms. _Genome Res._ 2017;27(10):1759–1768. doi: [10.1101/gr.220962.117](https://doi.org/10.1101/gr.220962.117)

  > Irimia M, Weatheritt RJ, Ellis JD, et al. A highly conserved program of neuronal microexons is misregulated in autistic brains. _Cell._ 2014;159(7):1511–1523. doi: [10.1016/j.cell.2014.11.035](https://doi.org/10.1016/j.cell.2014.11.035)

- **[FastQC](https://www.bioinformatics.babraham.ac.uk/projects/fastqc/)**

  > Andrews S. FastQC: A Quality Control Tool for High Throughput Sequence Data. 2010.

- **[Trim Galore!](https://www.bioinformatics.babraham.ac.uk/projects/trim_galore/)** and **[Cutadapt](https://cutadapt.readthedocs.io/)**

  > Krueger F. Trim Galore!: A wrapper around Cutadapt and FastQC.

  > Martin M. Cutadapt removes adapter sequences from high-throughput sequencing reads. _EMBnet.journal._ 2011;17(1):10–12. doi: [10.14806/ej.17.1.200](https://doi.org/10.14806/ej.17.1.200)

- **[MultiQC](https://multiqc.info)**

  > Ewels P, Magnusson M, Lundin S, Käller M. MultiQC: summarize analysis results for multiple tools and samples in a single report. _Bioinformatics._ 2016;32(19):3047–3048. doi: [10.1093/bioinformatics/btw354](https://doi.org/10.1093/bioinformatics/btw354)

- **[Nextflow](https://www.nextflow.io)**

  > Di Tommaso P, Chatzou M, Floden EW, Barja PP, Palumbo E, Notredame C. Nextflow enables reproducible computational workflows. _Nat Biotechnol._ 2017;35(4):316–319. doi: [10.1038/nbt.3820](https://doi.org/10.1038/nbt.3820)

- **[nf-core](https://nf-co.re)**

  > Ewels PA, Peltzer A, Fillinger S, et al. The nf-core framework for community-curated bioinformatics pipelines. _Nat Biotechnol._ 2020;38(3):276–278. doi: [10.1038/s41587-020-0439-x](https://doi.org/10.1038/s41587-020-0439-x)

## License

nf-vasttools is released under the [MIT License](LICENSE).
