import pandas as pd
import numpy as np
import plotly.graph_objects as go

def create_5_line_simulation_all_arrows(filename):
    print(f"Loading {filename}...")
    try:
        df = pd.read_csv(filename, sep='\s+')
    except Exception as e:
        print(f"Error reading file: {e}")
        return

    # ==========================================
    # 1. UNIT CORRECTION
    # ==========================================
    # Check if units are meters (small values) or mm (large values)
    is_trajectory_in_meters = df['PosX'].abs().mean() < 10
    
    # Standard dimensions in Millimeters
    ROW_SPACING_MM = 1.27      
    COL_SPACING_MM = 0.0706    
    
    # Scale Factor (1.0 for mm, 0.001 for meters)
    scale = 0.001 if is_trajectory_in_meters else 1.0
    unit_name = "Meters" if is_trajectory_in_meters else "Millimeters"
    print(f"Detected Units: {unit_name}. Applying scale factor: {scale}")

    # ==========================================
    # 2. GEOMETRY SETUP
    # ==========================================
    num_rows, num_sets, cols_per_set = 16, 99, 16
    total_cols = num_sets * cols_per_set

    # Calculate half-widths (Scaled)
    x_half = ((total_cols - 1) * COL_SPACING_MM / 2) * scale
    y_half = ((num_rows - 1) * ROW_SPACING_MM / 2) * scale

    # Arrow Length (scaled to be visible but not huge)
    arrow_len = x_half * 0.5 

    # 4 Corners (Local Coords) + Center (0,0,0)
    # We define them in a dictionary for easy looping
    points_local = {
        'TCP': np.array([0, 0, 0]),
        'C1':  np.array([-x_half, -y_half, 0]),
        'C2':  np.array([ x_half, -y_half, 0]),
        'C3':  np.array([ x_half,  y_half, 0]),
        'C4':  np.array([-x_half,  y_half, 0])
    }

    # ==========================================
    # 3. TRAJECTORY PROCESSING (The Lines)
    # ==========================================
    paths = {k: {'x': [], 'y': [], 'z': []} for k in points_local.keys()}
    
    stride = max(1, len(df) // 1500) 
    sampled_df = df.iloc[::stride]

    print("Calculating trajectory lines...")
    for _, row in sampled_df.iterrows():
        pos_vec = np.array([row['PosX'], row['PosY'], row['PosZ']])
        
        # Rotation Matrix
        R = np.array([
            [row['Xx'], row['Yx'], row['Zx']],  
            [row['Xy'], row['Yy'], row['Zy']],
            [row['Xz'], row['Yz'], row['Zz']]
        ])

        # Calculate Global Position for ALL 5 points
        for name, local_pt in points_local.items():
            # Global = R @ Local + Pos
            global_pt = (R @ local_pt) + pos_vec
            
            paths[name]['x'].append(global_pt[0])
            paths[name]['y'].append(global_pt[1])
            paths[name]['z'].append(global_pt[2])

    # ==========================================
    # 4. ARROW PROCESSING (The Orientation Frames)
    # ==========================================
    # Dictionary to hold arrow segments for X, Y, Z axes
    arrows = {'X': {'x':[], 'y':[], 'z':[]}, 
              'Y': {'x':[], 'y':[], 'z':[]}, 
              'Z': {'x':[], 'y':[], 'z':[]}}

    # Use a larger stride for arrows so it doesn't look like a hairball
    arrow_stride = max(1, len(df) // 50) 
    arrow_data = df.iloc[::arrow_stride]

    print("Generating orientation arrows for all lines...")
    for _, row in arrow_data.iterrows():
        pos_vec = np.array([row['PosX'], row['PosY'], row['PosZ']])
        
        # Rotation Matrix
        R = np.array([
            [row['Xx'], row['Yx'], row['Zx']],  
            [row['Xy'], row['Yy'], row['Zy']],
            [row['Xz'], row['Yz'], row['Zz']]
        ])

        # Extract Basis Vectors (Direction of the arrows)
        # These are the columns of the rotation matrix
        vx = R[:, 0] * arrow_len # X-axis vector
        vy = R[:, 1] * arrow_len # Y-axis vector
        vz = R[:, 2] * arrow_len # Z-axis vector

        # Calculate Global Positions for all 5 points again
        for name, local_pt in points_local.items():
            start_pt = (R @ local_pt) + pos_vec
            
            # Helper to add line segments
            def add_arrow_seg(axis_key, start, vec):
                end = start + vec
                arrows[axis_key]['x'].extend([start[0], end[0], None])
                arrows[axis_key]['y'].extend([start[1], end[1], None])
                arrows[axis_key]['z'].extend([start[2], end[2], None])

            add_arrow_seg('X', start_pt, vx)
            add_arrow_seg('Y', start_pt, vy)
            add_arrow_seg('Z', start_pt, vz)

    # ==========================================
    # 5. VISUALIZATION
    # ==========================================
    fig = go.Figure()

    # A. Plot The 5 Path Lines
    # Colors: TCP=Black, Corners=Discrete Colors
    line_colors = {'TCP': 'black', 'C1': 'red', 'C2': 'orange', 'C3': 'blue', 'C4': 'cyan'}
    line_width = {'TCP': 5, 'C1': 2, 'C2': 2, 'C3': 2, 'C4': 2}
    
    for name in points_local.keys():
        fig.add_trace(go.Scatter3d(
            x=paths[name]['x'], y=paths[name]['y'], z=paths[name]['z'],
            mode='lines', name=f'{name} Path',
            line=dict(color=line_colors[name], width=line_width[name])
        ))

    # B. Plot The Orientation Arrows
    # X-Axis (Red)
    fig.add_trace(go.Scatter3d(
        x=arrows['X']['x'], y=arrows['X']['y'], z=arrows['X']['z'],
        mode='lines', name='Local X (Width)',
        line=dict(color='red', width=3)
    ))
    # Y-Axis (Green)
    fig.add_trace(go.Scatter3d(
        x=arrows['Y']['x'], y=arrows['Y']['y'], z=arrows['Y']['z'],
        mode='lines', name='Local Y (Height)',
        line=dict(color='green', width=3)
    ))
    # Z-Axis (Blue)
    fig.add_trace(go.Scatter3d(
        x=arrows['Z']['x'], y=arrows['Z']['y'], z=arrows['Z']['z'],
        mode='lines', name='Local Z (Normal)',
        line=dict(color='blue', width=3)
    ))

    # C. Layout
    fig.update_layout(
        title=f'Full 5-Point Simulation with Orientation Frames ({unit_name})',
        scene=dict(
            xaxis_title='X',
            yaxis_title='Y',
            zaxis_title='Z',
            aspectmode='data'
        ),
        template='plotly_white'
    )

    output_file = "simulation_5.html"
    fig.write_html(output_file)
    print(f"Saved to {output_file}")
    fig.show()

if __name__ == "__main__":
    create_5_line_simulation_all_arrows('O1.txt')