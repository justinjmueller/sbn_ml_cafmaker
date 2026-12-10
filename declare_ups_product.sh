#!/usr/bin/env bash

function USAGE() {
    echo "Usage: $0 <product> <version> <qualifiers>" >&2
    return 1
}

# $1 --> product
# $2 --> version
# $3 --> comma separated list of qualifiers e.g. e26:prof,e26:debug
if [[ $# -lt 3 ]] ; then
    USAGE
    exit 1
fi

# Only products we know how to write files for
case "$1" in
    "sbn_ml_cafmaker") ;;
    *)
        echo "Unsupported product: $1" >&2
        exit 1
        ;;
esac

# Look for the appropriate .version directory and make it
# one level up as this script will run only for the ml cafmaker
#VERSIONDIR="$1/$2.version"
VERSIONDIR="$(pwd)/$2.version"
mkdir -p "${VERSIONDIR}" || exit 1
upsDest="$(pwd)/$2/ups/$1.table"
upsDir=$(dirname "${upsDest}")

# A big library of dependencies...
# Key format: <product>.<version>.<n>  (n only disambiguates entries)
declare -A deps=(
    ["sbn_ml_cafmaker.v0_0.1"]="sbnanaobj v10_00_14"
    ["sbn_ml_cafmaker.v0_0.2"]="hdf5 v1_12_2b"
    ["sbn_ml_cafmaker.v0_1.1"]="sbnanaobj v10_00_15"
    ["sbn_ml_cafmaker.v0_1.2"]="hdf5 v1_12_2b"
    ["sbn_ml_cafmaker.v0_2.1"]="sbnanaobj v10_14_02_10"
    ["sbn_ml_cafmaker.v0_2.2"]="hdf5 v1_12_2b"
)

# Split the comma separated qualifier list
IFS="," read -r -a quals <<< "$3"

kern=$(uname -r | awk -F "-" '{print $1}') ; kern=${kern%.*}
glib=$(ldd --version | grep ldd | awk -F " " '{print $NF}')
whoami=$(id -un)
whatyearisit=$(date -u +%Y-%m-%dT%H.%M.%S | tr 'T' ' ')

# Make the version files, one per qualifier.
for qual in "${quals[@]}" ; do
    echo "${qual}"
    scoreQual=${qual//:/_}

    VERSION_FILE="${VERSIONDIR}/Linux64bit+${kern}-${glib}_${scoreQual}"
    # just in case, remove old version files
    rm -f "${VERSION_FILE}"

    # Subtly different version files...
    case "$1" in
        "sbn_ml_cafmaker")
            cat <<EOF >> "${VERSION_FILE}"
FILE = version
PRODUCT = $1
VERSION = $2

FLAVOR = Linux64bit+${kern}-${glib}
QUALIFIERS     = ${qual}
  DECLARER     = ${whoami}
  DECLARED     = ${whatyearisit} UTC
  MODIFIER     = ${whoami}
  MODIFIED     = ${whatyearisit} UTC
  PROD_DIR     = $1/$2
  UPS_DIR      = ups
  TABLE_FILE   = $1.table
EOF
            ;; # sbn_ml_cafmaker
    esac # Which product are we writing for?
done # Loop over qualifiers

# Write the table file: ONE file, a Group per qualifier, a single Common section.
tableFile="table-$1.file"
rm -f "${tableFile}"

case "$1" in
    "sbn_ml_cafmaker")

        cat <<EOF > "${tableFile}"
File    = table
Product = $1

# ---------------------------------------
Group:

EOF
        for qual in "${quals[@]}" ; do
            QU1=$(echo "${qual}" | cut -d':' -f1)
            QU2=$(echo "${qual}" | cut -d':' -f2)
            repQual=${qual//:/-}   # must be computed per qualifier, here

            cat <<EOF >> "${tableFile}"
  Flavor     = ANY
  Qualifiers = "${qual}"

  Action = defineFQ
    envSet(SBN_ML_CAFMAKER_DIR, \${UPS_PROD_DIR})
    envSet(SBN_ML_CAFMAKER_FQ_DIR, \${UPS_PROD_DIR}/\${UPS_PROD_FLAVOR}-${repQual})

  Action = ExtraSetup
EOF
            # Dependencies. Keys are matched anchored, so v0_1 never matches
            # v0_10. $2 may be the full version (v0_2_2) or the key version
            # (v0_2), so also try it with the last _N stripped. Sorted for a
            # stable order.
            nDeps=0
            while IFS= read -r depKey ; do
                if [[ "${depKey}" == "$1.$2."* || "${depKey}" == "$1.${2%_*}."* ]] ; then
                    dep=${deps[$depKey]}
                    QUAL=" -q +${QU1}:+${QU2}"
                    if [[ $dep == *"gcc"* ]] ; then
                        QUAL=""
                    fi
                    echo "    setupRequired(${dep}${QUAL})" >> "${tableFile}"
                    nDeps=$((nDeps + 1))
                fi
            done < <(printf '%s\n' "${!deps[@]}" | sort)
            if [[ ${nDeps} -eq 0 ]] ; then
                echo "WARNING: no dependencies found for $1 $2 (qualifier ${qual})" >&2
            fi
            echo "" >> "${tableFile}"
        done # loop over product qualifiers

        # Finish up table file. Backticks are escaped so they reach the file.
        cat <<EOF >> "${tableFile}"
Common:
  Action = setup
    setupEnv()
    prodDir()
    exeActionRequired(defineFQ)
    envSet(SBN_ML_CAFMAKER_VERSION, \${UPS_PROD_VERSION})
    # look for the include subdirectory
    envSet(SBN_ML_CAFMAKER_INC, \${SBN_ML_CAFMAKER_DIR}/include)
    # look for the lib subdirectory
    envSet(SBN_ML_CAFMAKER_LIB, \${SBN_ML_CAFMAKER_FQ_DIR}/lib)
    if ( test \`uname\` = "Darwin" )
      envPrepend(DYLD_LIBRARY_PATH, \${SBN_ML_CAFMAKER_FQ_DIR}/lib)
    else()
      envPrepend(LD_LIBRARY_PATH, \${SBN_ML_CAFMAKER_FQ_DIR}/lib)
    endif ( test \`uname\` = "Darwin" )
    # look for the bin subdirectory
    envPrepend(PATH, \${SBN_ML_CAFMAKER_FQ_DIR}/bin)
    # useful variables
    envPrepend(ROOT_INCLUDE_PATH, \${SBN_ML_CAFMAKER_INC} )
    envPrepend(CMAKE_PREFIX_PATH, \${SBN_ML_CAFMAKER_FQ_DIR} )
    envPrepend(PKG_CONFIG_PATH, \${SBN_ML_CAFMAKER_FQ_DIR} )

    # required products
    exeActionRequired(ExtraSetup)
End:
EOF
        ;; # end sbn_ml_cafmaker
esac

echo "MOVING UPS TABLE FILE TO ITS DESTINATION"
echo "mkdir -p ${upsDir}"
if ! mkdir -p "${upsDir}" || [[ ! -d "${upsDir}" ]] ; then
    echo "Cannot create UPS destination ${upsDir}, aborting" >&2
    exit 1
fi

if [[ ! -f "${upsDest}" ]] ; then
    mv "${tableFile}" "${upsDest}"
else
    # NOTE: appends a whole table (with its own File/Product header) to the
    # existing one; kept from the original behaviour.
    echo "" >> "${upsDest}"
    cat "${tableFile}" >> "${upsDest}"
    rm -f "${tableFile}"
fi
