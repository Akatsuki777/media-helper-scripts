#!/bin/bash
# Scans a folder for all MKV files, extracts audio track information, 
# and generates a CSV file with the sizes of each audio track in MB.

# Variables
input_folder=$1

output_file="audio_track_sizes.csv"

default_flags_ffprobe='-v error -select_streams a -show_entries stream=index,codec_name,sample_rate,channels -of csv=p=0'

processed_file_count=0

stream_keys=()

declare -A global_track_record
declare -A seen_files
declare -A size_map

# Functions
array_contains() {
    # 1. Create a reference to the actual array name passed in
    local -n arr=$1
    local seeking=$2

    # 2. Loop directly over the array (safely preserves spaces)
    for element in "${arr[@]}"; do
        if [[ "$element" == "$seeking" ]]; then
            return 0 
        fi
    done

    return 1 
}

extract_audio_track_sizes() {
    local input_file=$1
    local stream_index=$2
    local tmp_file
    tmp_file=$(mktemp)

    # Extract the track
    ffmpeg -nostdin -v error -y -i "$input_file" -map 0:"$stream_index" -c copy -f data "$tmp_file"
    
    stat -c%s "$tmp_file"
    
    # Clean up the temp file
    rm -f "$tmp_file"
}

extract_audio_tracks() {
    local input_file=$1
    local filename
    filename=$(basename "$input_file" | sed 's/,/ - /g')
    seen_files["$filename"]=1

    local track_index=0

    while read -r track; do
            [ -z "$track" ] && continue

            local stream_index
            local codec_name
            local channels
            local sample_rate
            

            index=$track_index
            track_index=$((track_index + 1))

            stream_index=$(echo "$track" | cut -d',' -f1)
            codec_name=$(echo "$track" | cut -d',' -f2)
            channels=$(echo "$track" | cut -d',' -f3)
            sample_rate=$(echo "$track" | cut -d',' -f4)

            local size
            size=$(extract_audio_track_sizes "$input_file" "$stream_index")

            size=$(awk -v size="$size" 'BEGIN {printf "%.2f", size / (1024 * 1024)}') # Convert bytes to MB cleanly

            local key="${index}_${codec_name}_ch${channels}_${sample_rate}Hz"

            # Track unique global keys (Now safely updates the parent array!)
            if ! array_contains stream_keys "$key"; then
                stream_keys+=("$key")
            fi

            # Save to global record using a composite key
            global_track_record["$filename|$key"]=$size
        done < <(ffprobe $default_flags_ffprobe "$input_file") 
}

make_csv() {
    # Write Header
    echo -n "FileName" > "$output_file"
    for key in "${stream_keys[@]}"; do
        echo -n ",$key" >> "$output_file"
    done
    echo "" >> "$output_file"

    # Write Data rows
    for file in "${!seen_files[@]}"; do
        echo -n "$file" >> "$output_file"
        for key in "${stream_keys[@]}"; do
            # Fetch using the composite key, default to 0 if empty
            local size=${global_track_record["$file|$key"]:-0}
            size_map["$key"]=$(awk -v current="${size_map["$key"]}" -v new="$size" 'BEGIN {print current + new}')
            echo -n ",${size}MB" >> "$output_file"
        done
        echo "" >> "$output_file"
    done
    
    # Summary row
    echo -n "Total" >> "$output_file"
    for key in "${stream_keys[@]}"; do
        local final_size="${size_map["$key"]:-0}"
        echo -n ",${final_size}MB" >> "$output_file"
    done
    echo "" >> "$output_file"

    echo "CSV generated successfully!!"
}

# Main

if [ -z "$input_folder" ]; then
    echo "Usage: $0 <input_folder>"
    exit 1
fi

if [ ! -d "$input_folder" ]; then
    echo "Error: Directory '$input_folder' does not exist."
    exit 1
fi

total_files=$(find "$input_folder" -type f -name "*.mkv" | wc -l)
if [ "$total_files" -eq 0 ]; then
    echo "No MKV files found in the specified folder."
    exit 0
fi

echo "Scanning folder: $input_folder for MKV files..."

while IFS= read -r -d '' input_file; do
    ((processed_file_count++))
    printf "\rProcessing Files: (%d/%d)" "$processed_file_count" "$total_files"
    extract_audio_tracks "$input_file"
done < <(find "$input_folder" -type f -name "*.mkv" -print0)

# Ensure unique, sorted keys for columns
mapfile -t stream_keys < <(printf "%s\n" "${stream_keys[@]}" | sort -u)

make_csv

column -s, -t "$output_file" 

rm -rf "$output_file"
